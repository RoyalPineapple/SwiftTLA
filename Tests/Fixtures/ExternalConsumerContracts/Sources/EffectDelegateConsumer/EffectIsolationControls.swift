import Foundation
import SwiftTLA
import SwiftTLAMacros

/// A sender whose `flush` arrives at a receiver over a wire. The other requests of both leave the model.
@TLAModel
struct RecorderLink {
    @TLAModel(effects: DeviceCommand.self)
    struct Sender {
        fileprivate(set) var sent: Bool = false

        @Action mutating func cancel() throws {
            try #when(!sent)
            sent = true
            effects.mark(name: "queued", enabled: true)
            effects.flush()
        }
    }

    @TLAModel(effects: DeviceCommand.self)
    struct Receiver {
        fileprivate(set) var attempt: Int = 7

        @Action mutating func cancel() throws {
            try #when(attempt == 7)
            effects.stopWriter(attempt: attempt)
            attempt = 8
            effects.stopWriter(attempt: attempt)
            effects.mark(name: "finished", enabled: true)
        }
    }

    @Child private(set) var sender = Sender()
    @Child private(set) var receiver = Receiver()

    @Wiring var wires: Wires<Self> {
        Wire(\.sender, .flush, to: \.receiver, .cancel)
        Passthrough(\.sender, .cancel, as: "start")
        Passthrough(\.sender, .mark, as: "senderMark")
        Ignored(\.sender, .stopWriter)
        Passthrough(\.receiver, .stopWriter)
        Passthrough(\.receiver, .mark)
        Ignored(\.receiver, .flush)
    }
}

let expectedRecorderRequests: [DeviceCommand] = [
    .stopWriter(attempt: 7), .stopWriter(attempt: 8), .mark(name: "finished", enabled: true)
]

func recordBoundary(_ message: String) {
    // This write reaches the parent even if the worker aborts immediately afterwards.
    FileHandle.standardOutput.write(Data("Recorder boundary · \(message)\n".utf8))
}

/// The request each output of `RecorderLink` stands for.
func command(_ output: RecorderLink.Machine.Output) -> DeviceCommand? {
    if case .senderMark(let values) = output { return .mark(name: values.0, enabled: values.1) }
    if case .mark(let values) = output { return .mark(name: values.0, enabled: values.1) }
    if case .stopWriter(let attempt) = output { return .stopWriter(attempt: attempt) }
    return nil
}

@MainActor
func exerciseWired() throws {
    var observed: [DeviceCommand] = []
    var attempts: [Int] = []
    let session = try RecorderLink.Machine.makeMachine().connect { output, state in
        observed += command(output).map { [$0] } ?? []
        attempts.append(state.receiver.attempt)
    }
    try session.send(.start)
    // The sender's mark leaves with its step; the receiver's three requests leave with the delivery, after it.
    guard observed == [.mark(name: "queued", enabled: true)] + expectedRecorderRequests, attempts == [7, 8, 8, 8]
    else { throw ContractError.failed }
    recordBoundary("wired-main delivered in order after each step")
}

actor RecorderWorker {
    func exerciseActorNeutral() throws {
        var observed: [DeviceCommand] = []
        let session = try Recorder.Machine.makeMachine().connect { command, _ in
            self.preconditionIsolated()
            observed.append(command)
        }
        try session.send(.cancel)
        guard observed == expectedRecorderRequests, session.machine.state.attempt == 8
        else { throw ContractError.failed }
        recordBoundary("neutral-worker delivered in order")
    }
}
