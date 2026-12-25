import SwiftTLA
import SwiftTLAMacros

@TLAModel
public struct Recorder {
    @Outputs
    public enum Output: Hashable, Sendable {
        case stopWriter(attempt: Int)
        case mark(name: String, enabled: Bool)
        case flush
    }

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
@TLAModel
struct RecorderLink {
    @Outputs
    enum Output: Hashable, Sendable {
        case stopWriter(attempt: Int)
        case mark(name: String, enabled: Bool)
        case flush
    }

    @TLAModel
    struct Sender {
        @Outputs
        enum Output: Hashable, Sendable {
            case stopWriter(attempt: Int)
            case mark(name: String, enabled: Bool)
            case flush
        }

        fileprivate(set) var sent: Bool = false

        @Action mutating func cancel() throws {
            try #when(!sent)
            sent = true
            outputs.mark(name: "queued", enabled: true)
            outputs.flush()
        }
    }

    @TLAModel
    struct Receiver {
        @Outputs
        enum Output: Hashable, Sendable {
            case stopWriter(attempt: Int)
            case mark(name: String, enabled: Bool)
            case flush
        }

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
        try #when(receiver.attempt == 7)
        try sender.cancel()
    }

    @Outputs(of: \Self.sender)
    private mutating func senderSaid(_ output: Sender.Output) throws {
        switch output {
        case .mark(let name, let enabled): outputs.mark(name: name, enabled: enabled)
        case .flush: try receiver.cancel()
        case .stopWriter: break
        }
    }

    @Outputs(of: \Self.receiver)
    private mutating func receiverSaid(_ output: Receiver.Output) {
        switch output {
        case .mark(let name, let enabled): outputs.mark(name: name, enabled: enabled)
        case .stopWriter(let attempt): outputs.stopWriter(attempt: attempt)
        case .flush: outputs.flush()
        }
    }
}
