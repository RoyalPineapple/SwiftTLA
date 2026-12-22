import SwiftTLA
import SwiftTLAMacros

@TLAModel(outputs: DeviceCommand.self)
public struct Recorder {
    private(set) public var attempt: Int = 7

    @Action public mutating func cancel() throws {
        try #when(attempt == 7)
        outputs.stopWriter(attempt: attempt)
        attempt = 8
        outputs.stopWriter(attempt: attempt)
        outputs.mark(name: "finished", enabled: true)
    }

    @Action public mutating func finished() throws {
        try #when(attempt == 8)
        outputs.flush()
    }

    @Action public mutating func ambiguous() throws {
        let flush = try #oneOf(Set<Bool>([false, true]))
        if flush {
            outputs.flush()
        } else {
            outputs.stopWriter(attempt: attempt)
        }
    }
}

/// A sender whose `flush` reaches a receiver inside the same step. The other requests of both leave the model, as its
/// own outputs: every case of its `@Outputs` enum is one it sends.
@TLAModel(outputs: DeviceCommand.self)
struct RecorderLink {
    @TLAModel(outputs: DeviceCommand.self)
    struct Sender {
        fileprivate(set) var sent: Bool = false

        @Action mutating func cancel() throws {
            try #when(!sent)
            sent = true
            outputs.mark(name: "queued", enabled: true)
            outputs.flush()
        }
    }

    @TLAModel(outputs: DeviceCommand.self)
    struct Receiver {
        fileprivate(set) var attempt: Int = 7

        @Action mutating func cancel() throws {
            try #when(attempt == 7)
            outputs.stopWriter(attempt: attempt)
            attempt = 8
            outputs.stopWriter(attempt: attempt)
            outputs.mark(name: "finished", enabled: true)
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
        case .mark(let name, let enabled): outputs.mark(name: name, enabled: enabled)
        case .flush: try receiver.cancel()
        case .stopWriter: break
        }
    }

    @Outputs(of: \Self.receiver)
    private mutating func receiverSaid(_ output: DeviceCommand) {
        switch output {
        case .mark(let name, let enabled): outputs.mark(name: name, enabled: enabled)
        case .stopWriter(let attempt): outputs.stopWriter(attempt: attempt)
        case .flush: outputs.flush()
        }
    }
}
