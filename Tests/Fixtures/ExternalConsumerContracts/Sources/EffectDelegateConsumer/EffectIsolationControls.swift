import Foundation
import Observation
import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum RecorderPair {
    @TLAModel
    enum Sender {
        struct State { var sent = false }
        enum Action: String, CaseIterable, Sendable { case cancel }

        static var spec: TLASpec {
            #spec(State.self, actions: Action.self, effects: DeviceCommand.self) { state, effects in
                Do(Action.cancel, when: !state.sent) {
                    state.sent.set(true)
                    effects.mark(name: "queued", enabled: true)
                    effects.flush()
                }
            }
        }
    }

    @TLAModel
    enum Receiver {
        struct State { var attempt = 7 }
        enum Action: String, CaseIterable, Sendable { case cancel }

        static var spec: TLASpec {
            #spec(State.self, actions: Action.self, effects: DeviceEffects.self) { state, effects in
                Do(Action.cancel, when: state.attempt == 7) {
                    effects.stopWriter(attempt: state.attempt)
                    state.attempt.set(8)
                    effects.stopWriter(attempt: state.attempt)
                    effects.mark(name: "finished", enabled: true)
                }
            }
        }
    }

    static var spec: TLASpec {
        #spec(running: Sender.self, Receiver.self) { sender, receiver, link in
            Deliver(sender.effects.flush, to: receiver, as: .cancel)
        }
    }
}

let expectedRecorderRequests: [DeviceCommand] = [
    .stopWriter(attempt: 7), .stopWriter(attempt: 8), .mark(name: "finished", enabled: true)
]

func recordBoundary(_ message: String) {
    // This write reaches the parent even if the worker aborts immediately afterwards.
    FileHandle.standardOutput.write(Data("Recorder boundary · \(message)\n".utf8))
}

@MainActor
func makeTracingDriver() async -> any DeviceEffects {
    let driver = Driver()
    driver.onCommand = { _ in recordBoundary("isolated receiver called") }
    return driver
}

@MainActor
func exercisePaired() throws {
    let driver = Driver()
    var expected = try RecorderPair.Machine.makeMachine()
    var observed: [DeviceCommand] = []
    let session = expected.connect { _ in
        (sender: { observed.append($0) }, receiver: driver)
    }
    try expected.send(.sender(.cancel))
    var callbackSnapshots: [RecorderPair.Interleaving.Snapshot] = []
    driver.onCommand = { command in
        observed.append(command)
        callbackSnapshots.append(session.machine.interleaving.snapshot)
    }
    defer { driver.onCommand = nil }
    try session.send(.sender(.cancel))
    guard observed == [.mark(name: "queued", enabled: true)] + expectedRecorderRequests,
          callbackSnapshots == Array(repeating: expected.interleaving.snapshot, count: 3),
          session.machine.interleaving.snapshot == expected.interleaving.snapshot,
          session.machine.state.sender.sent && session.machine.state.receiver.attempt == 8
    else { throw ContractError.failed }
    recordBoundary("pair-main delivered in order after commit")
}

actor RecorderWorker {
    func exerciseSingle(driver: any DeviceEffects) throws {
        let session = try Recorder.Machine.makeMachine().connect { _ in driver }
        let before = session.machine.snapshot
        withObservationTracking {
            _ = session.machine.snapshot
        } onChange: {
            recordBoundary("single-worker machine will change")
        }
        recordBoundary("single-worker connected")
        do {
            try session.send(.cancel)
        } catch is TransitionEffectIsolationMismatch {
            guard session.machine.snapshot == before else { throw ContractError.failed }
            recordBoundary("single-worker refused before commit")
            return
        }
        throw ContractError.failed
    }

    func exercisePair(driver: any DeviceEffects) throws {
        var received: [DeviceCommand] = []
        let session = try RecorderPair.Machine.makeMachine().connect { _ in
            (sender: { command in
                received.append(command)
                recordBoundary("neutral receiver called")
            }, receiver: driver)
        }
        let before = session.machine.interleaving.snapshot
        withObservationTracking {
            _ = session.machine.interleaving.snapshot
        } onChange: {
            recordBoundary("paired-worker machine will change")
        }
        recordBoundary("paired-worker connected")
        do {
            try session.send(.sender(.cancel))
        } catch is TransitionEffectIsolationMismatch {
            guard received.isEmpty, session.machine.interleaving.snapshot == before else { throw ContractError.failed }
            recordBoundary("paired-worker refused before commit")
            return
        }
        throw ContractError.failed
    }

    func exerciseActorNeutral() throws {
        var observed: [DeviceCommand] = []
        let session = try CommandRecorder.Machine.makeMachine().connect { _ in
            { command in
                self.preconditionIsolated()
                observed.append(command)
            }
        }
        try session.send(.cancel)
        guard observed == [.stopWriter(attempt: 7), .mark(name: "finished", enabled: true)],
              session.machine.state.attempt == 8
        else { throw ContractError.failed }
        recordBoundary("neutral-worker delivered in order")
    }
}
