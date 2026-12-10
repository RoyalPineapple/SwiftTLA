import AVPipeline
import Bluetooth
import CoreBluetooth
import Foundation
import SwiftTLA
import SwiftTLANativeCompiler
import XCTest

final class GeneratedAppleModelTests: XCTestCase {
    func testWorkflowsExportTheirUserGoals() throws {
        // The two models are nested in the pair, so the pair's declaration is what the compiler reads.
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/Bluetooth/BluetoothLink.swift")
        let model = try CompiledModel(contentsOf: source, declarationNamed: "BluetoothLink")
        func check(_ run: BluetoothLink.Machine.ValidationScenario, goal: BluetoothLink.Machine.Property) throws {
            let property = try XCTUnwrap(run.formalPropertyNames[goal])
            XCTAssertEqual(try model.render(validation: run).checkNames, [property])
            let report = try run.checkReport(maximumStates: 10_000)
            guard case .reached(let path, _)? = report.goals[goal] else { return XCTFail(report.description) }
            XCTAssertGreaterThan(path.count, 1)
        }
        try check(BluetoothChecks.scanning, goal: .central_canScan)
        try check(BluetoothChecks.serviceDiscovery, goal: .device_canBrowseServices)
    }

    // THE SEEDED BUG of Documentation/Proposals/CheckingMachinesTogether.md, section 6:
    // delete `effects.connectionsLost()` from the central's `resetting` step in BluetoothLink.swift.
    // Each model alone still passes. This test then fails on `LiveDeviceNeedsRadio` with the counterexample
    //   .central_poweredOn, .device_connect, .deliver_device_requestLink, .central_resetting
    // (found by the native check of a copy of these models on Linux; this package was not built there).
    func testTheCentralAndADeviceTogetherKeepTheirRule() throws {
        let report = try BluetoothChecks.link.checkReport(maximumStates: 10_000)
        guard case .exhausted(let graph) = report.outcome else { return XCTFail(report.description) }
        for check in ["LiveDeviceNeedsRadio", "NoUnacceptedMessage", "NoQueueOverfill"] {
            XCTAssertTrue(report.description.contains(check + "  HELD in every checked state"), report.description)
        }
        XCTAssertEqual(graph.temporalResults[.RefusalArrives]?.status, .satisfied)
        guard case .reached? = report.goals[.canBrowseWhileScanning] else { return XCTFail(report.description) }
    }

    @MainActor
    func testTheLivePairDeliversTheMessagesBetweenTheTwoMachines() throws {
        final class Radio: DeviceEffects {
            var commands: [String] = []
            func requestLink() { commands.append("requestLink") }
            func closeConnection() { commands.append("closeConnection") }
            func discoverServices() { commands.append("discoverServices") }
        }
        let radio = Radio()
        var requests: [CentralEffect] = []
        let session = try BluetoothLink.Machine.makeMachine().connect { _ in
            (central: { requests.append($0) }, device: radio)
        }

        // The radio is off: the central refuses the request, and the refusal disconnects the device.
        try session.send(.device(.connect))
        XCTAssertEqual(session.machine.state.device.phase, .disconnected)

        try session.send(.central(.poweredOn))
        try session.send(.device(.connect))
        XCTAssertEqual(session.machine.state.device.phase, .connecting)
        try session.send(.device(.connected))
        // Losing the radio reaches the device before `send` returns.
        try session.send(.central(.poweredOff))
        XCTAssertEqual(session.machine.state.device.phase, .disconnected)
        // Only the unwired effect reached a receiver. `requestLink` and `connectionsLost` are wired.
        XCTAssertEqual(requests, [.openConnection])
        XCTAssertEqual(radio.commands, [])
    }

    func testCommandLineWalkthroughRunsWithoutOpeningBluetooth() throws {
        let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let client = Process()
        client.executableURL = products.appendingPathComponent("bluetooth-cli")
        client.arguments = ["--exercise"]
        let output = Pipe()
        client.standardOutput = output
        try client.run()
        let transcript = try XCTUnwrap(try output.fileHandleForReading.readToEnd())
        client.waitUntilExit()
        XCTAssertEqual(client.terminationStatus, 0)
        let lines = String(decoding: transcript, as: UTF8.self).split(whereSeparator: \.isNewline)
        XCTAssertEqual(lines, [
            "poweredOn → poweredOn", "startScan → scanning · requested startScanning",
            "stopScan → poweredOn · requested stopScanning", "connect → connecting · requested requestLink",
            "connected → connected", "beginDiscovery → discovering · requested discoverServices",
            "finishDiscovery → ready", "disconnect → disconnected",
            "central poweredOn → central poweredOn · device disconnected",
            "device connect → central poweredOn · device connecting",
            "device connected → central poweredOn · device connected",
            "central poweredOff → central poweredOff · device disconnected"
        ])
    }

    @MainActor
    func testBluetoothGeneratedLifecycleExposesScanActions() async throws {
        var requests: [CentralEffect] = []
        let session = try BluetoothLink.Central.Machine.makeMachine().connect { _ in
            { requests.append($0) }
        }
        try session.send(.unauthorized)
        // A step into a phase without a radio tells the device, also when the radio was not on before.
        XCTAssertEqual(requests, [.connectionsLost])
        try session.send(.poweredOn)
        XCTAssertTrue(try session.machine.isEnabled(.startScan))
        XCTAssertFalse(try session.machine.isEnabled(.stopScan))

        try session.send(.startScan)
        XCTAssertEqual(requests, [.connectionsLost, .startScanning])
        let scanning = session.machine.state
        XCTAssertEqual(scanning.phase, .scanning)
        XCTAssertFalse(try session.machine.isEnabled(.startScan))
        XCTAssertTrue(try session.machine.isEnabled(.stopScan))

        try session.send(.stopScan)
        XCTAssertEqual(requests, [.connectionsLost, .startScanning, .stopScanning])
        let poweredOn = session.machine.state
        XCTAssertEqual(poweredOn.phase, .poweredOn)
    }

    func testBluetoothManagerStatesMapToTypedActions() {
        XCTAssertEqual(BluetoothLink.Central.Action(managerState: .poweredOn), .poweredOn)
        XCTAssertEqual(BluetoothLink.Central.Action(managerState: .poweredOff), .poweredOff)
        XCTAssertEqual(BluetoothLink.Central.Action(managerState: .unknown), .unknown)
    }

    @MainActor
    func testUnsolicitedDisconnectEntersThroughTheLiveEventSender() async throws {
        final class Radio: DeviceEffects {
            var commands: [String] = []
            func requestLink() { commands.append("requestLink") }
            func closeConnection() { commands.append("closeConnection") }
            func discoverServices() { commands.append("discoverServices") }
        }
        let radio = Radio()
        var event: (@Sendable (BluetoothLink.Device.Action) async throws -> Void)?
        let session = try BluetoothLink.Device.Machine.makeMachine().connect { send in
            event = send
            return radio
        }
        let receive = try XCTUnwrap(event)
        try session.send(.connect)
        try await receive(.connected)
        try await receive(.disconnect)
        XCTAssertEqual(session.machine.state.phase, .disconnected)
        XCTAssertEqual(try session.machine.describeEffects(arrivingAt: session.machine.snapshot), [])
        XCTAssertEqual(radio.commands, ["requestLink"])
    }

    func testPeripheralGeneratedLifecycle() async throws {
        var machine = try BluetoothLink.Device.Machine.makeMachine()
        try machine.send(.connect)
        try machine.send(.connected)
        try machine.send(.beginDiscovery)
        try machine.send(.finishDiscovery)
        let ready = machine.state
        XCTAssertEqual(ready.phase, .ready)
        try machine.send(.disconnect)
        let disconnected = machine.state
        XCTAssertEqual(disconnected.phase, .disconnected)

        var failedDiscovery = try BluetoothLink.Device.Machine.makeMachine()
        try failedDiscovery.send(.connect)
        try failedDiscovery.send(.connected)
        try failedDiscovery.send(.beginDiscovery)
        try failedDiscovery.send(.discoveryFailed)
        XCTAssertEqual(failedDiscovery.state.phase, .connected)
        try failedDiscovery.send(.beginDiscovery)
        try failedDiscovery.send(.cancelConnection)
        XCTAssertThrowsError(try failedDiscovery.send(.finishDiscovery))
        try failedDiscovery.send(.disconnect)
        XCTAssertTrue(try failedDiscovery.isEnabled(.connect))
    }

    func testSaveFailureAndLateCallbackCannotSaveAnotherRecording() throws {
        var camera = try CameraWorkflow.Machine.makeMachine(configuration: .init(attemptLimit: 8, mediaLimit: 2))
        try camera.send(.start)
        try camera.send(.ready)
        try camera.send(.record)
        try camera.send(.writerFinished(attempt: 1))
        try camera.send(.saveCompleted(result: .init(.failed, attempt: 1)))
        XCTAssertEqual(camera.state.lastSavedAttempt, 0)
        XCTAssertEqual(camera.state.lastFailedAttempt, 1)
        try camera.send(.record)
        let before = camera.snapshot
        XCTAssertThrowsError(try camera.send(.writerFinished(attempt: 1)))
        XCTAssertEqual(camera.snapshot, before)
        XCTAssertEqual(camera.state.phase, .recording)
        XCTAssertEqual(camera.state.currentAttempt, 2)
        try camera.send(.cancelRecording)
        try camera.send(.writerFinished(attempt: 2))
        try camera.send(.discardCompleted(result: .init(.failed, attempt: 2)))
        XCTAssertEqual(camera.state.lastFailedAttempt, 2)
        XCTAssertEqual(camera.state.lastSavedAttempt, 0)
        XCTAssertEqual(camera.state.phase, .live)
    }
}
