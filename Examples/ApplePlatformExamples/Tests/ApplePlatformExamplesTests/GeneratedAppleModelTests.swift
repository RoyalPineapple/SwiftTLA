import AVPipeline
import Bluetooth
import CoreBluetooth
import Foundation
import XCTest

final class GeneratedAppleModelTests: XCTestCase {
    func testWorkflowsExportTheirUserGoals() throws {
        XCTAssertEqual(try BluetoothModel.render().checkNames, Set(["canScan"]))
        XCTAssertEqual(try PeripheralModel.render().checkNames, Set(["canBrowseServices"]))
        XCTAssertEqual(try CameraWorkflow.render().checkNames, Set(["canRecord"]))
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
        let phases = String(decoding: transcript, as: UTF8.self).split(separator: "\n").map {
            $0.components(separatedBy: " → ").last
        }
        XCTAssertEqual(phases, ["poweredOn", "scanning", "poweredOn", "connecting", "connected", "discovering", "ready"])
    }

    func testBluetoothGeneratedLifecycleExposesScanActions() async throws {
        var machine = try BluetoothModel.makeMachine()
        try machine.send(.unauthorized)
        try machine.send(.poweredOn)
        XCTAssertTrue(try machine.isEnabled(.startScan))
        XCTAssertFalse(try machine.isEnabled(.stopScan))

        try machine.send(.startScan)
        let scanning = machine.state
        XCTAssertEqual(scanning.phase, .scanning)
        XCTAssertFalse(try machine.isEnabled(.startScan))
        XCTAssertTrue(try machine.isEnabled(.stopScan))

        try machine.send(.stopScan)
        let poweredOn = machine.state
        XCTAssertEqual(poweredOn.phase, .poweredOn)
    }

    func testBluetoothManagerStatesMapToTypedActions() {
        XCTAssertEqual(BluetoothModel.Action(managerState: .poweredOn), .poweredOn)
        XCTAssertEqual(BluetoothModel.Action(managerState: .poweredOff), .poweredOff)
        XCTAssertEqual(BluetoothModel.Action(managerState: .unknown), .unknown)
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

    func testSuccessfulFileCallbackAfterCancelDiscardsTheMovie() throws {
        var camera = try CameraWorkflow.makeMachine()
        try camera.send(.ready)
        try camera.send(.record)
        try camera.send(.cancelRecording)
        XCTAssertEqual(try camera.finishRecording(fileWasWritten: true), .recordingCancelled)
        XCTAssertTrue(try camera.isEnabled(.record))

        try camera.send(.record)
        XCTAssertEqual(try camera.finishRecording(fileWasWritten: true), .recordingSucceeded)
        try camera.send(.record)
        XCTAssertEqual(try camera.finishRecording(fileWasWritten: false), .recordingFailed)
    }

    func testLateDelegateCannotConsumeANewerRecordingAttempt() throws {
        var recording = RecordingAttempt()
        let first = try XCTUnwrap(recording.begin())
        XCTAssertTrue(recording.finish(id: first))
        let second = try XCTUnwrap(recording.begin())
        XCTAssertNil(recording.begin())
        XCTAssertFalse(recording.finish(id: first))
        XCTAssertEqual(recording.id, second)
        XCTAssertTrue(recording.finish(id: second))
        XCTAssertFalse(recording.finish(id: second))
    }
}
