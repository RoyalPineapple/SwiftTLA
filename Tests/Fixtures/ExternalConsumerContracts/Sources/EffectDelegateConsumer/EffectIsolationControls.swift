import Foundation
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct RecorderPair {
    @TLAModel(effects: DeviceCommand.self)
    struct Sender {
        fileprivate(set) var sent: Bool = false

        @Action mutating func cancel() throws {
            try require(!sent)
            sent = true
            effects.mark(name: "queued", enabled: true)
            effects.flush()
        }
    }

    @TLAModel(effects: DeviceCommand.self)
    struct Receiver {
        fileprivate(set) var attempt: Int = 7

        @Action mutating func cancel() throws {
            try require(attempt == 7)
            effects.stopWriter(attempt: attempt)
            attempt = 8
            effects.stopWriter(attempt: attempt)
            effects.mark(name: "finished", enabled: true)
        }
    }

    @PairBuilder
    static func pair(sender: MachineInPair<Sender>, receiver: MachineInPair<Receiver>, link: PairLink) -> [any PairComponent] {
        Deliver(sender.effects.flush, to: receiver, as: .cancel)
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
func exercisePaired() throws {
    let driver = Driver()
    var expected = try RecorderPair.Machine.makeMachine()
    var observed: [DeviceCommand] = []
    let session = expected.connect { _ in
        (sender: { observed.append($0) }, receiver: { driver.record($0) })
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
    func exerciseActorNeutral() throws {
        var observed: [DeviceCommand] = []
        let session = try Recorder.Machine.makeMachine().connect { _ in
            { command in
                self.preconditionIsolated()
                observed.append(command)
            }
        }
        try session.send(.cancel)
        guard observed == expectedRecorderRequests, session.machine.state.attempt == 8
        else { throw ContractError.failed }
        recordBoundary("neutral-worker delivered in order")
    }
}
