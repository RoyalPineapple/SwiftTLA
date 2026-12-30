import Foundation
import SwiftTLA

let expectedRecorderRequests: [Recorder.Output] = [
    .stopWriter(attempt: 7), .stopWriter(attempt: 8), .mark(name: "finished", enabled: true)
]

func recordBoundary(_ message: String) {
    // This write reaches the parent even if the worker aborts immediately afterwards.
    FileHandle.standardOutput.write(Data("Recorder boundary · \(message)\n".utf8))
}

@MainActor
func exerciseWired() throws {
    var observed: [RecorderLink.Output] = []
    var attempts: [Int] = []
    let session = try _CheckedSubject<RecorderLink>(configuredWith: .init()).connect { output, state in
        observed.append(output)
        attempts.append(state.receiver.attempt)
    }
    try session.send(.start)
    // The sender's mark and the receiver's three requests leave with the one step of `start`, in the order made.
    let expected: [RecorderLink.Output] = [
        .mark(name: "queued", enabled: true), .stopWriter(attempt: 7), .stopWriter(attempt: 8), .mark(name: "finished", enabled: true)
    ]
    guard observed == expected, attempts == [8, 8, 8, 8]
    else { throw ContractError.failed }
    recordBoundary("wired-main delivered in order after each step")
}

actor RecorderWorker {
    func exerciseActorNeutral() throws {
        var observed: [Recorder.Output] = []
        let session = try Recorder(configuredWith: .init()).connect { command, _ in
            self.preconditionIsolated()
            observed.append(command)
        }
        try session.send(.cancel)
        guard observed == expectedRecorderRequests, session.machine.attempt == 8
        else { throw ContractError.failed }
        recordBoundary("neutral-worker delivered in order")
    }
}
