import AVPipeline
import Bluetooth
import CoreBluetooth
import Foundation
import SwiftTLA
import XCTest

final class GeneratedAppleModelTests: XCTestCase {
    @MainActor
    func testTheLiveModelDeliversTheMessagesBetweenItsTwoMembers() throws {
        var outputs: [BluetoothLink.Machine.Output] = []
        var devicePhases: [BluetoothLink.Device.Phase] = []
        let session = try BluetoothLink.Machine.makeMachine().connect { output, state in
            outputs.append(output)
            devicePhases.append(state.device.phase)
        }

        // The radio is off: the central refuses the request, and the refusal disconnects the device.
        try session.send(.connect)
        XCTAssertTrue(try session.machine.isEnabled(.connect))

        try session.send(.poweredOn)
        try session.send(.connect)
        XCTAssertTrue(try session.machine.isEnabled(.connected))
        try session.send(.connected)
        XCTAssertFalse(try session.machine.isEnabled(.connect))
        // Losing the radio reaches the device before `send` returns.
        try session.send(.poweredOff)
        XCTAssertTrue(try session.machine.isEnabled(.connect))
        // Only the outputs the model passes out leave it. `requestLink` and `connectionsLost` are taken by its handlers.
        XCTAssertEqual(outputs, [.openConnection])
        XCTAssertEqual(devicePhases, [.connecting])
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
            "central poweredOn → connect enabled",
            "device connect → connect disabled · requested openConnection",
            "device connected → connect disabled",
            "central poweredOff → connect enabled"
        ])
    }

    @MainActor
    func testBluetoothGeneratedLifecycleExposesScanActions() async throws {
        var requests: [BluetoothLink.Central.Output] = []
        let session = try BluetoothLink.Central.Machine.makeMachine().connect { effect, _ in requests.append(effect) }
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
        var commands: [String] = []
        let session = try BluetoothLink.Device.Machine.makeMachine().connect { effect, _ in commands.append("\(effect)") }
        try session.send(.connect)
        try session.send(.connected)
        try session.send(.disconnect)
        XCTAssertEqual(session.machine.state.phase, .disconnected)
        XCTAssertEqual(try session.machine.describeEffects(arrivingAt: session.machine.snapshot), [])
        XCTAssertEqual(commands, ["requestLink"])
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
        try camera.send(.saveCompleted(attempt: 1, outcome: .failed))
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
        try camera.send(.discardCompleted(attempt: 2, outcome: .failed))
        XCTAssertEqual(camera.state.lastFailedAttempt, 2)
        XCTAssertEqual(camera.state.lastSavedAttempt, 0)
        XCTAssertEqual(camera.state.phase, .live)
    }
}
