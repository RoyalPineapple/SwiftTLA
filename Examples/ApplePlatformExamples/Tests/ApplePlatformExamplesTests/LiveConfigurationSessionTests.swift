import AVPipeline
import Bluetooth
import Foundation
import MergeAlgorithm
import SwiftTLA
import XCTest

/// Each example app's machine, made the way the app makes it, runs a whole session of the app.
///
/// The checks and the other tests make small machines. The apps do not: the camera counts attempts up to
/// `Int.max`, and the merge takes lists of 200,000 values. A step whose cost grows with the configuration
/// passes every small test and stops the app. These sessions use the apps' own constructors.
final class LiveConfigurationSessionTests: XCTestCase {
    /// Stops the test process when a session is still running after `seconds`.
    ///
    /// A step that builds a domain of the live configuration does not return, and it takes memory until the
    /// host has none. A time assertion after the session would never run. Call the result when the session ends.
    private func stopProcess(after seconds: Int, running session: String) -> () -> Void {
        let stop = DispatchWorkItem { fatalError("\(session) was still running after \(seconds) seconds") }
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(seconds), execute: stop)
        return { stop.cancel() }
    }

    /// Records what the camera's machine asks of its driver.
    @MainActor
    private final class CameraRequests {
        var log: [String] = []
        func record(_ effect: CameraEffects) {
            switch effect {
            case .startCapture: log.append("startCapture")
            case .capturePhoto: log.append("capturePhoto")
            case .showPreview(let item): log.append("showPreview \(item)")
            case .dismissPreview: log.append("dismissPreview")
            case .removeItem(let item): log.append("removeItem \(item)")
            case .startWriter(let attempt): log.append("startWriter \(attempt)")
            case .stopWriter(let attempt): log.append("stopWriter \(attempt)")
            case .keepClip(let attempt): log.append("keepClip \(attempt)")
            case .discardClip(let attempt): log.append("discardClip \(attempt)")
            }
        }
    }

    private func label(of action: CameraWorkflow.Action) -> CameraWorkflow.Action.Label {
        switch action {
        case .start: .start
        case .ready: .ready
        case .startFailed: .startFailed
        case .takePhoto: .takePhoto
        case .photoFinished: .photoFinished
        case .photoFailed: .photoFailed
        case .record: .record
        case .stopRecording: .stopRecording
        case .cancelRecording: .cancelRecording
        case .writerFinished: .writerFinished
        case .writerFailed: .writerFailed
        case .saveCompleted: .saveCompleted
        case .discardCompleted: .discardCompleted
        case .preview: .preview
        case .closePreview: .closePreview
        case .deleteItem: .deleteItem
        }
    }

    /// One row of a camera session: the action, the state after it, and the work it requests.
    private struct CameraStep {
        let action: CameraWorkflow.Action
        let phase: CameraWorkflow.Phase
        var attempt = 0
        var saved = 0
        var failed = 0
        var previewed = 0
        var requests: [String] = []
    }

    // The actions are the ones `Camera`, the app's buttons and `CameraDriver` send, in an order the app produces:
    // a failed start, two photos, a saved clip, a discarded clip, a clip whose writer fails, and the roll.
    private static let cameraSession: [CameraStep] = [
        .init(action: .start, phase: .opening, requests: ["startCapture"]),
        .init(action: .startFailed, phase: .starting),
        .init(action: .start, phase: .opening, requests: ["startCapture"]),
        .init(action: .ready, phase: .live),
        .init(action: .takePhoto, phase: .takingPhoto, requests: ["capturePhoto"]),
        .init(action: .photoFinished, phase: .live),
        .init(action: .takePhoto, phase: .takingPhoto, requests: ["capturePhoto"]),
        .init(action: .photoFailed, phase: .live),
        // Stop and Save.
        .init(action: .record, phase: .recording, attempt: 1, requests: ["startWriter 1"]),
        .init(action: .stopRecording, phase: .stopping, attempt: 1, requests: ["stopWriter 1"]),
        .init(action: .writerFinished(attempt: 1), phase: .saving, attempt: 1, requests: ["keepClip 1"]),
        .init(action: .saveCompleted(result: .init(.succeeded, attempt: 1)), phase: .live, attempt: 1, saved: 1),
        // Discard Recording.
        .init(action: .record, phase: .recording, attempt: 2, saved: 1, requests: ["startWriter 2"]),
        .init(action: .cancelRecording, phase: .cancelling, attempt: 2, saved: 1, requests: ["stopWriter 2"]),
        .init(action: .writerFinished(attempt: 2), phase: .discarding, attempt: 2, saved: 1, requests: ["discardClip 2"]),
        .init(action: .discardCompleted(result: .init(.succeeded, attempt: 2)), phase: .live, attempt: 2, saved: 1),
        // The writer fails, and the temporary file cannot be removed.
        .init(action: .record, phase: .recording, attempt: 3, saved: 1, requests: ["startWriter 3"]),
        .init(action: .stopRecording, phase: .stopping, attempt: 3, saved: 1, requests: ["stopWriter 3"]),
        .init(action: .writerFailed(attempt: 3), phase: .discarding, attempt: 3, saved: 1, requests: ["discardClip 3"]),
        .init(action: .discardCompleted(result: .init(.failed, attempt: 3)), phase: .live, attempt: 3, saved: 1, failed: 3),
        // The save fails.
        .init(action: .record, phase: .recording, attempt: 4, saved: 1, failed: 3, requests: ["startWriter 4"]),
        .init(action: .writerFinished(attempt: 4), phase: .saving, attempt: 4, saved: 1, failed: 3, requests: ["keepClip 4"]),
        .init(action: .saveCompleted(result: .init(.failed, attempt: 4)), phase: .live, attempt: 4, saved: 1, failed: 4),
        // The roll: play an item, close it, delete the item on show, delete another from Live.
        .init(action: .preview(item: 2), phase: .reviewing, attempt: 4, saved: 1, failed: 4, previewed: 2,
              requests: ["showPreview 2"]),
        .init(action: .closePreview, phase: .live, attempt: 4, saved: 1, failed: 4, requests: ["dismissPreview"]),
        .init(action: .preview(item: 2), phase: .reviewing, attempt: 4, saved: 1, failed: 4, previewed: 2,
              requests: ["showPreview 2"]),
        .init(action: .deleteItem(item: 2), phase: .live, attempt: 4, saved: 1, failed: 4,
              requests: ["dismissPreview", "removeItem 2"]),
        .init(action: .deleteItem(item: 1), phase: .live, attempt: 4, saved: 1, failed: 4, requests: ["removeItem 1"])
    ]

    @MainActor
    func testTheCameraAppMachineRunsAWholeSessionWithinASecond() throws {
        let finished = stopProcess(after: 20, running: "the camera session")
        defer { finished() }
        let requests = CameraRequests()
        let clock = ContinuousClock()
        let start = clock.now
        let session = try CameraWorkflow.Machine.live().connect { effect, _ in requests.record(effect) }
        XCTAssertEqual(session.machine.configuration, .init(attemptLimit: .max, mediaLimit: .max))
        for (index, step) in Self.cameraSession.enumerated() {
            let name = "step \(index + 1), \(step.action)"
            // The app enables a control by asking the machine.
            XCTAssertTrue(try session.machine.isEnabled(step.action), name)
            requests.log = []
            try session.send(step.action)
            let state = session.machine.state
            XCTAssertEqual(state.phase, step.phase, name)
            XCTAssertEqual(state.currentAttempt, step.attempt, name)
            XCTAssertEqual(state.lastSavedAttempt, step.saved, name)
            XCTAssertEqual(state.lastFailedAttempt, step.failed, name)
            XCTAssertEqual(state.previewedItem, step.previewed, name)
            XCTAssertEqual(requests.log, step.requests, name)
        }
        // A callback of an earlier attempt, a result for an attempt never made, and an item that is no roll ID.
        let before = session.machine.snapshot
        try session.send(.record)
        for late: CameraWorkflow.Action in [
            .writerFinished(attempt: 4), .writerFailed(attempt: 0), .saveCompleted(result: .init(.succeeded, attempt: 5)),
            .discardCompleted(result: .init(.failed, attempt: .max)), .preview(item: 0), .deleteItem(item: -1)
        ] {
            XCTAssertFalse(try session.machine.isEnabled(late), "\(late)")
            XCTAssertThrowsError(try session.send(late), "\(late)")
        }
        XCTAssertEqual(session.machine.state.currentAttempt, 5)
        XCTAssertNotEqual(session.machine.snapshot, before)
        let elapsed = clock.now - start

        XCTAssertEqual(Set(Self.cameraSession.map { label(of: $0.action) }), Set(CameraWorkflow.Action.Label.allCases))
        // Building one domain of the live configuration takes longer than any test run. A second is generous
        // for these 35 sends and 34 queries in a debug build.
        XCTAssertLessThan(elapsed, .seconds(1))
    }

    /// The central and one device, connected the way `Bluetooth` and `Device` connect them: the device's
    /// `requestLink` arrives at the central as `linkRequested`, and the central's `connectionsLost`
    /// disconnects a device that is not disconnected.
    @MainActor
    private final class BluetoothApp {
        /// A message one machine's handler passes to the other. A handler does not send: the app sends each message
        /// after the send that made it returns.
        private enum Message {
            case central(BluetoothLink.Central.Action)
            case device(BluetoothLink.Device.Action)
        }

        var central: MachineSession<BluetoothLink.Central.Machine>!
        var device: MachineSession<BluetoothLink.Device.Machine>!
        var log: [String] = []
        var sent: (central: Set<BluetoothLink.Central.Action>, device: Set<BluetoothLink.Device.Action>) = ([], [])
        private var messages: [Message] = []

        init() throws {
            central = try BluetoothLink.Central.Machine.live().connect { [unowned self] effect, _ in
                self.log.append("\(effect)")
                if effect == .connectionsLost { self.messages.append(.device(.disconnect)) }
            }
            device = try BluetoothLink.Device.Machine.live().connect { [unowned self] effect, _ in
                self.log.append("\(effect)")
                if effect == .requestLink { self.messages.append(.central(.linkRequested)) }
            }
        }

        func send(_ action: BluetoothLink.Central.Action, file: StaticString = #filePath, line: UInt = #line) {
            sent.central.insert(action)
            XCTAssertNoThrow(try central.send(action), "central \(action)", file: file, line: line)
            deliverMessages(file: file, line: line)
        }

        func send(_ action: BluetoothLink.Device.Action, file: StaticString = #filePath, line: UInt = #line) {
            sent.device.insert(action)
            XCTAssertNoThrow(try device.send(action), "device \(action)", file: file, line: line)
            deliverMessages(file: file, line: line)
        }

        /// Sends the messages the handlers kept, in order, and those that their sends make in turn.
        private func deliverMessages(file: StaticString, line: UInt) {
            while !messages.isEmpty {
                switch messages.removeFirst() {
                case .central(let action):
                    sent.central.insert(action)
                    XCTAssertNoThrow(try central.send(action), "central \(action)", file: file, line: line)
                case .device(let action):
                    // A device that is already disconnected drops it.
                    guard (try? device.machine.isEnabled(action)) == true else { continue }
                    sent.device.insert(action)
                    XCTAssertNoThrow(try device.send(action), "device \(action)", file: file, line: line)
                }
            }
        }

        /// Sends one action and compares both phases and the work requested since the last call.
        func expect(_ central: BluetoothLink.Central.Phase, _ device: BluetoothLink.Device.Phase, requested: [String] = [],
                    file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(self.central.machine.state.phase, central, file: file, line: line)
            XCTAssertEqual(self.device.machine.state.phase, device, file: file, line: line)
            XCTAssertEqual(log, requested, file: file, line: line)
            log = []
        }
    }

    @MainActor
    func testTheBluetoothAppMachinesRunAWholeSessionWithinASecond() throws {
        let finished = stopProcess(after: 20, running: "the Bluetooth session")
        defer { finished() }
        let clock = ContinuousClock()
        let start = clock.now
        let app = try BluetoothApp()
        app.expect(.unknown, .disconnected)
        // CoreBluetooth reports the radio. Each step into a phase without a radio tells the device.
        app.send(.resetting); app.expect(.resetting, .disconnected, requested: ["connectionsLost"])
        app.send(.poweredOn); app.expect(.poweredOn, .disconnected)
        app.send(.startScan); app.expect(.scanning, .disconnected, requested: ["startScanning"])
        // Connect, and discover services with one failure.
        app.send(.connect); app.expect(.scanning, .connecting, requested: ["requestLink", "openConnection"])
        app.send(.connected); app.expect(.scanning, .connected)
        app.send(.beginDiscovery); app.expect(.scanning, .discovering, requested: ["discoverServices"])
        app.send(.discoveryFailed); app.expect(.scanning, .connected)
        app.send(.beginDiscovery); app.expect(.scanning, .discovering, requested: ["discoverServices"])
        app.send(.finishDiscovery); app.expect(.scanning, .ready)
        app.send(.stopScan); app.expect(.poweredOn, .ready, requested: ["stopScanning"])
        // Disconnect from the row, then connect again.
        app.send(.cancelConnection); app.expect(.poweredOn, .disconnecting, requested: ["closeConnection"])
        app.send(.disconnect); app.expect(.poweredOn, .disconnected)
        app.send(.connect); app.expect(.poweredOn, .connecting, requested: ["requestLink", "openConnection"])
        app.send(.connected); app.expect(.poweredOn, .connected)
        // The radio goes away: the device loses its connection before `send` returns.
        app.send(.poweredOff); app.expect(.poweredOff, .disconnected, requested: ["connectionsLost"])
        // The radio is off: the central refuses the request.
        app.send(.connect); app.expect(.poweredOff, .disconnected, requested: ["requestLink", "connectionsLost"])
        app.send(.unauthorized); app.expect(.unauthorized, .disconnected, requested: ["connectionsLost"])
        app.send(.unsupported); app.expect(.unsupported, .disconnected, requested: ["connectionsLost"])
        app.send(.unknown); app.expect(.unknown, .disconnected, requested: ["connectionsLost"])
        let elapsed = clock.now - start

        XCTAssertEqual(app.sent.central, Set(BluetoothLink.Central.Action.allCases))
        XCTAssertEqual(app.sent.device, Set(BluetoothLink.Device.Action.allCases))
        XCTAssertLessThan(elapsed, .seconds(1))
    }

    /// The window opens with these two lists typed in. Step sends one action for each press.
    @MainActor
    func testTheMergeAppStepsThroughTheListsItOpensWith() throws {
        let finished = stopProcess(after: 20, running: "the merge of the opening lists")
        defer { finished() }
        let clock = ContinuousClock()
        let start = clock.now
        let session = MergeSession()
        session.load(left: [1, 3, 3, 5, 8], right: [2, 3, 8, 9])
        XCTAssertEqual(session.status, .ready)
        var presses = 0
        while session.status == .ready || session.status == .stepping {
            session.step()
            presses += 1
            XCTAssertEqual(session.steps.count, presses)
            guard presses < 100 else { return XCTFail("the merge of nine values took 100 steps") }
        }
        // Nine picks, six appends, the pick that leaves the loop, and finish.
        XCTAssertEqual(session.status, .finished(steps: 17))
        XCTAssertEqual(session.machine?.state.merged, [1, 2, 3, 5, 8, 9])
        XCTAssertEqual(session.steps.prefix(4).map(\.action), [.pick, .append, .pick, .append])
        XCTAssertEqual(session.steps.last?.action, .finish)
        XCTAssertEqual(session.steps.last?.next, .Terminating)
        // `Terminating` marks the end. The session never sends it.
        XCTAssertEqual(Set(session.steps.map(\.action)), Set(SortedMerge.Action.allCases).subtracting([.Terminating]))
        XCTAssertLessThan(clock.now - start, .seconds(1))
    }

    /// Random Lists fills in up to 200,000 values for each input. Step and Run then use a machine of that size.
    @MainActor
    func testTheMergeAppRunsTheLongestListsItsMenuOffers() async throws {
        var generator = SeededGenerator(state: 0x5EED_2026)
        let count = try XCTUnwrap(MergeSession.randomListLengths.max())
        XCTAssertEqual(count, 200_000)
        let left = MergeSession.randomList(count: count, using: &generator)
        let right = MergeSession.randomList(count: count, using: &generator)
        let expected = Set(left).union(right).sorted()

        let clock = ContinuousClock()
        let start = clock.now
        let session = MergeSession()
        session.load(left: left, right: right)
        XCTAssertEqual(session.status, .ready)
        for _ in 0..<50 { session.step() }
        XCTAssertEqual(session.status, .stepping)
        XCTAssertEqual(session.steps.count, 50)
        XCTAssertEqual(session.steps.prefix(2).map(\.action), [.pick, .append])
        XCTAssertEqual(session.steps[1].state.merged, [expected[0]])
        await session.run()
        let elapsed = clock.now - start

        // One pick for each input value, one append for each distinct value, the pick that leaves the loop, and finish.
        XCTAssertEqual(session.status, .finished(steps: 2 * count + expected.count + 2))
        XCTAssertEqual(session.machine?.state.merged, expected)
        // About 650,000 steps: 1.4 seconds in a debug build on a Linux container. A step that reads or copies a
        // whole list would take hours.
        XCTAssertLessThan(elapsed, .seconds(60))
    }
}
