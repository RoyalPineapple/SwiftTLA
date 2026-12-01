import AVPipeline
import Bluetooth
import CoreBluetooth
import Foundation
import XCTest

final class GeneratedAppleModelTests: XCTestCase {
    func testWorkflowsExportTheirUserGoals() throws {
        XCTAssertEqual(try BluetoothModel.render().checkNames, Set(["canScan"]))
        XCTAssertEqual(try PeripheralModel.render().checkNames, Set(["canBrowseServices"]))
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

    func testBluetoothGeneratedLifecycleExposesScanActions() async throws {
        var machine = try BluetoothModel.makeMachine()
        try machine.send(.unauthorized)
        try machine.send(.poweredOn)
        XCTAssertTrue(try machine.isEnabled(.startScan))
        XCTAssertFalse(try machine.isEnabled(.stopScan))

        try machine.send(.startScan)
        XCTAssertEqual(try machine.requestedEffects(), [.startScanning])
        let scanning = machine.state
        XCTAssertEqual(scanning.phase, .scanning)
        XCTAssertFalse(try machine.isEnabled(.startScan))
        XCTAssertTrue(try machine.isEnabled(.stopScan))

        try machine.send(.stopScan)
        XCTAssertEqual(try machine.requestedEffects(), [.stopScanning])
        let poweredOn = machine.state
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
            var commands: [PeripheralEffectsRequests.Request] = []
            func openConnection() { commands.append(.openConnection) }
            func closeConnection() { commands.append(.closeConnection) }
            func discoverServices() { commands.append(.discoverServices) }
        }
        let radio = Radio()
        var event: (@Sendable (PeripheralModel.Action) async throws -> Void)?
        let session = try PeripheralModel.makeMachine().live { send in
            event = send
            return radio
        }
        let receive = try XCTUnwrap(event)
        try session.send(.connect)
        try await receive(.connected)
        try await receive(.disconnect)
        XCTAssertEqual(session.machine.state.phase, .disconnected)
        XCTAssertEqual(try session.machine.requestedEffects(), [])
        XCTAssertEqual(radio.commands, [.openConnection])
    }

    func testPeripheralGeneratedLifecycle() async throws {
        var machine = try PeripheralModel.makeMachine()
        try machine.send(.connect)
        try machine.send(.connected)
        try machine.send(.beginDiscovery)
        try machine.send(.finishDiscovery)
        let ready = machine.state
        XCTAssertEqual(ready.phase, .ready)
        try machine.send(.disconnect)
        let disconnected = machine.state
        XCTAssertEqual(disconnected.phase, .disconnected)

        var failedDiscovery = try PeripheralModel.makeMachine()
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
        var camera = try CameraWorkflow.makeMachine(configuration: .init(attemptLimit: 8, mediaLimit: 2))
        try camera.send(.start)
        try camera.send(.ready)
        try camera.send(.record)
        try camera.send(.writerFinished(attempt: 1))
        try camera.send(.saveFailed(attempt: 1))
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
        try camera.send(.discardFailed(attempt: 2))
        XCTAssertEqual(camera.state.lastFailedAttempt, 2)
        XCTAssertEqual(camera.state.lastSavedAttempt, 0)
        XCTAssertEqual(camera.state.phase, .live)
    }
}
