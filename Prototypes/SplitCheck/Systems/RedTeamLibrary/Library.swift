import SwiftTLA
import SwiftTLAMacros

// Minimal repros of checker behaviour the red team ran into. Not split pieces.

/// 1. A `@Reachable` claim that is never reached. The guide says that is a failure; the report's first line says
///    "held: every checked claim holds" and `#check` records no issue.
@TLAModel
struct NeverTrue {
    private(set) var flag = false

    @Action mutating func stay() {
    }

    @Reachable var flagCanBeSet: Bool { flag }
}

/// 2a. A full inner door alone. The forwarder's `forward` must put a message at its own linked sink's door; while
///     that door is full, does the checker call the waiting `forward` an unaccepted message?
@TLAModel
struct Sink {
    @Action mutating func take() {
    }
}

@TLAModel
struct Forwarder {
    @Linked var sink = Sink()

    @Action mutating func forward() throws {
        try $sink.send(.take)
    }
}

@TLAModel
struct DoorFullSource {
    @Linked var forwarder = Forwarder()
    private(set) var sent = 0

    @Action mutating func send() throws {
        try #when(sent < 2)
        sent += 1
        try $forwarder.send(.forward)
    }
}

/// 2b. A full outbox alone. The talker's `talk` must put an output in its own outbox; while the outbox is full, does
///     the checker call the waiting `talk` an unaccepted message?
@TLAModel
struct Talker {
    @Outputs
    enum Output: Hashable, Sendable {
        case said
    }

    @Action mutating func talk() {
        outputs.said()
    }
}

@TLAModel
struct OutboxFullSource {
    @Linked var talker = Talker()
    private(set) var sent = 0
    private(set) var heard = 0

    @Action mutating func send() throws {
        try #when(sent < 2)
        sent += 1
        try $talker.send(.talk)
    }

    @Outputs(of: \Self.$talker)
    private mutating func talkerSaid(_ output: Talker.Output) {
        switch output {
        case .said: heard += 1
        }
    }
}
