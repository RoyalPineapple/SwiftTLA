import AVPipeline
import Bluetooth
import CoreBluetooth
import Foundation
import SwiftTLA
import SwiftTLANativeCompiler
import XCTest

final class GeneratedAppleModelTests: XCTestCase {
    func testWorkflowsExportTheirUserGoals() throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/Bluetooth")
        func check<S: ModelValidationScenario>(_ run: S, goal: S.Property) throws {
            let name = S.modelDeclarationName
            let model = try CompiledModel(contentsOf: directory.appendingPathComponent(name + ".swift"), declarationNamed: name)
            let property = try XCTUnwrap(run.formalPropertyNames[goal])
            XCTAssertEqual(try model.render(validation: run).checkNames, [property])
            let report = try run.checkReport(maximumStates: 100)
            guard case .reached(let path, _)? = report.goals[goal] else { return XCTFail(report.description) }
            XCTAssertGreaterThan(path.count, 1)
        }
        try check(BluetoothChecks.scanning, goal: .canScan)
        try check(PeripheralChecks.serviceDiscovery, goal: .canBrowseServices)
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
            "stopScan → poweredOn · requested stopScanning", "connect → connecting · requested openConnection",
            "connected → connected", "beginDiscovery → discovering · requested discoverServices",
            "finishDiscovery → ready", "disconnect → disconnected"
        ])
    }

    @MainActor
    func testBluetoothGeneratedLifecycleExposesScanActions() async throws {
        var requests: [ScanEffect] = []
        let session = try BluetoothModel.Machine.makeMachine().connect { _ in
            { requests.append($0) }
        }
        try session.send(.unauthorized)
        try session.send(.poweredOn)
        XCTAssertTrue(try session.machine.isEnabled(.startScan))
        XCTAssertFalse(try session.machine.isEnabled(.stopScan))

        try session.send(.startScan)
        XCTAssertEqual(requests, [.startScanning])
        let scanning = session.machine.state
        XCTAssertEqual(scanning.phase, .scanning)
        XCTAssertFalse(try session.machine.isEnabled(.startScan))
        XCTAssertTrue(try session.machine.isEnabled(.stopScan))

        try session.send(.stopScan)
        XCTAssertEqual(requests, [.startScanning, .stopScanning])
        let poweredOn = session.machine.state
        XCTAssertEqual(poweredOn.phase, .poweredOn)
    }

    func testBluetoothManagerStatesMapToTypedActions() {
        XCTAssertEqual(BluetoothModel.Action(managerState: .poweredOn), .poweredOn)
        XCTAssertEqual(BluetoothModel.Action(managerState: .poweredOff), .poweredOff)
        XCTAssertEqual(BluetoothModel.Action(managerState: .unknown), .unknown)
    }

    @MainActor
    func testUnsolicitedDisconnectEntersThroughTheLiveEventSender() async throws {
        final class Radio: PeripheralEffects {
            var commands: [String] = []
            func openConnection() { commands.append("openConnection") }
            func closeConnection() { commands.append("closeConnection") }
            func discoverServices() { commands.append("discoverServices") }
        }
        let radio = Radio()
        var event: (@Sendable (PeripheralModel.Action) async throws -> Void)?
        let session = try PeripheralModel.Machine.makeMachine().connect { send in
            event = send
            return radio
        }
        let receive = try XCTUnwrap(event)
        try session.send(.connect)
        try await receive(.connected)
        try await receive(.disconnect)
        XCTAssertEqual(session.machine.state.phase, .disconnected)
        XCTAssertEqual(try session.machine.describeEffects(arrivingAt: session.machine.snapshot), [])
        XCTAssertEqual(radio.commands, ["openConnection"])
    }

    func testPeripheralGeneratedLifecycle() async throws {
        var machine = try PeripheralModel.Machine.makeMachine()
        try machine.send(.connect)
        try machine.send(.connected)
        try machine.send(.beginDiscovery)
        try machine.send(.finishDiscovery)
        let ready = machine.state
        XCTAssertEqual(ready.phase, .ready)
        try machine.send(.disconnect)
        let disconnected = machine.state
        XCTAssertEqual(disconnected.phase, .disconnected)

        var failedDiscovery = try PeripheralModel.Machine.makeMachine()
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
