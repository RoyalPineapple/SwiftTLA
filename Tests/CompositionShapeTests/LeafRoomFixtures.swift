import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct LeafRoomPublisher {
    @Outputs enum Output: Hashable, Sendable { case pulse }
    private(set) var started = false

    @Process private static func run() async throws {
        try await first()
        while true { try await publish() }
    }

    @Step private mutating func first() {
        started = true
        outputs.pulse()
    }

    @Step private mutating func publish() { outputs.pulse() }

    // The local process can publish even when the enclosing outbox is full.
    @EventuallyAlways var ready: Bool {
        !started || (isEnabled(.action(.publish)) && isEnabled(.action(.publish)))
    }

    private var waiting: Bool { !isEnabled(.action(.publish)) }
    @LeadsTo(from: \Self.waiting) var beforeStart: Bool { !started }
    @EventuallyAlways var restarts: Bool { isEnabled(.action(.first)) }
}

@TLAModel
struct LeafRoomListener {
    @Linked(capacity: 1, outboxCapacity: 1) var sender = LeafRoomPublisher()
    private(set) var heard = false

    @Outputs(of: \Self.$sender)
    private mutating func receive(_ notice: LeafRoomPublisher.Output) {
        switch notice {
        case .pulse: heard = true
        }
    }
}
