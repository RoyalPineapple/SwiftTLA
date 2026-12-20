import Foundation
import SwiftTLA
import SwiftTLAMacros

/// A sender whose `flush` reaches a receiver inside the same step. The other requests of both leave the model, as its
/// own outputs: every case of its `@Effects` enum is one it sends.
@TLAModel(effects: DeviceCommand.self)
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

    @Owned private(set) var sender = Sender()
    @Owned private(set) var receiver = Receiver()

    @Action mutating func start() throws {
        try sender.cancel()
    }

    @Outputs(of: \Self.sender)
    private mutating func senderSaid(_ output: DeviceCommand) throws {
        switch output {
        case .mark(let name, let enabled): effects.mark(name: name, enabled: enabled)
        case .flush: try receiver.cancel()
        case .stopWriter: break
        }
    }

    @Outputs(of: \Self.receiver)
    private mutating func receiverSaid(_ output: DeviceCommand) {
        switch output {
        case .mark(let name, let enabled): effects.mark(name: name, enabled: enabled)
        case .stopWriter(let attempt): effects.stopWriter(attempt: attempt)
        case .flush: effects.flush()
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
func exerciseWired() throws {
    var observed: [DeviceCommand] = []
    var attempts: [Int] = []
    let session = try RecorderLink.Machine.makeMachine().connect { output, state in
        observed.append(output)
        attempts.append(state.receiver.attempt)
    }
    try session.send(.start)
    // The sender's mark and the receiver's three requests leave with the one step of `start`, in the order made.
    guard observed == [.mark(name: "queued", enabled: true)] + expectedRecorderRequests, attempts == [8, 8, 8, 8]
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
