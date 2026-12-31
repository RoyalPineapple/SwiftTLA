import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct RoomSink {
    private(set) var received = 0
    @Action mutating func accept() { received += 1 }
}

@TLAModel
struct RoomBell {
    @Outputs enum Output: Hashable, Sendable { case quiet, loud }
    @Action mutating func ring() { outputs.quiet() }
    @Action mutating func warn() { outputs.loud() }
}

@TLAModel
struct FilteredRoomBell {
    @Linked(capacity: 3, outboxCapacity: 1) var bell = RoomBell()
    private(set) var posted = false
    private(set) var heard = 0

    @Action mutating func post() throws {
        try #when(!posted)
        try $bell.send(.warn)
        try $bell.send(.ring)
        try $bell.send(.warn)
        posted = true
    }

    @Outputs(of: \Self.$bell)
    private mutating func hear(_ notice: RoomBell.Output) {
        switch notice {
        case .quiet: break
        case .loud: heard += 1
        }
    }
}

@TLAModel
struct QuietReceiver {
    @Outputs enum Output: Hashable, Sendable { case heard }
    private(set) var readings = 0

    @Action mutating func record() { readings += 1 }
    @Action mutating func announce() { outputs.heard() }
}

@TLAModel
struct UnfilteredRoomBell {
    @Linked(capacity: 3, outboxCapacity: 1) var bell = QuietReceiver()
    private(set) var posted = false
    private(set) var heard = 0

    @Action mutating func post() throws {
        try #when(!posted)
        try $bell.send(.announce)
        try $bell.send(.record)
        try $bell.send(.announce)
        posted = true
    }

    @Outputs(of: \Self.$bell)
    private mutating func hear(_ notice: QuietReceiver.Output) {
        switch notice {
        case .heard: heard += 1
        }
    }
}

@TLAModel
struct RoomDoor {
    @Owned private(set) var bell = RoomBell()
    @Linked(capacity: 3) var first = RoomSink()
    @Linked(capacity: 3) var second = RoomSink()
    @Action mutating func ring() { bell.ring() }
    @Action mutating func warn() { bell.warn() }
    @Outputs(of: \Self.bell)
    private mutating func hear(_ notice: RoomBell.Output) throws {
        switch notice {
        case .quiet: break
        case .loud:
            try $first.send(.accept)
            try $first.send(.accept)
            try $second.send(.accept)
        }
    }
}

@TLAModel
struct RoomSwitchboard {
    @Linked var left: RoomSink
    @Linked var right: RoomSink
    @Owned private(set) var bell = RoomBell()
    @Action mutating func ring() { bell.ring() }
    @Outputs(of: \Self.bell)
    private mutating func hear(_ notice: RoomBell.Output) throws {
        switch notice {
        case .quiet: try $left.send(.accept)
        case .loud: try $right.send(.accept)
        }
        try $left.send(.accept)
    }
}

@TLAModel
struct RoomHall {
    @Linked(capacity: 3) var sink = RoomSink()
    @Owned private(set) var board = RoomSwitchboard(left: \Self.$sink, right: \Self.$sink)
    @Action mutating func ring() { board.ring() }
}

@TLAModel
struct RoomSplitHall {
    @Linked(capacity: 3) var first = RoomSink()
    @Linked(capacity: 3) var second = RoomSink()
    @Owned private(set) var board = RoomSwitchboard(left: \Self.$first, right: \Self.$second)
    @Action mutating func ring() { board.ring() }
}

/// Only an admitted call may reach the assertion. Draining the inbox makes the next call unsafe.
@TLAModel
struct RoomBeforeCall {
    @Linked(capacity: 1) var sink = RoomSink()
    private(set) var posted = false

    @Action mutating func post() throws {
        assert(!posted)
        try $sink.send(.accept)
        posted = true
    }
}

/// Both choices leave the same queues. No endpoint comparison can recover the send order.
@TLAModel
struct OrderedPosts {
    @Linked(capacity: 3) var first = RoomSink()
    @Linked(capacity: 3) var second = RoomSink()
    private(set) var posted = false

    @Action mutating func post() throws -> Bool {
        try #when(!posted)
        let order = try #oneOf(0...1)
        posted = true
        if order == 0 {
            try $second.send(.accept)
            try $first.send(.accept)
        } else {
            try $first.send(.accept)
            try $second.send(.accept)
        }
        try $first.send(.accept)
        return posted
    }

    @Invariant var noPost: Bool { !posted }
}

/// Only the addressed copy can decide whether a send is possible. The
/// assertion is reached on an enabled send after the first one.
@TLAModel
struct RoomAtCopy {
    @Linked(capacity: 1) var sinks: [MemberID<RoomSink>: RoomSink] = [:]
    private(set) var posted = false

    @Action mutating func add(_ id: MemberID<RoomSink>) throws {
        try #when($sinks[id] == nil)
        $sinks.insert(RoomSink(), forKey: id)
    }

    @Action mutating func post(_ id: MemberID<RoomSink>) throws {
        try #when($sinks[id] != nil)
        try $sinks[id]?.send(.accept)
        assert(!posted)
        posted = true
    }
}

@TLAModel
struct RoomRelay {
    @Linked var sink = RoomSink()
    private(set) var posted = false

    @Action mutating func post() throws {
        if !posted {
            try $sink.send(.accept)
            posted = true
        }
    }
}

@TLAModel
struct RoomAtDelivery {
    @Linked var relay = RoomRelay()
    @Action mutating func submit() throws { try $relay.send(.post) }
}

@TLAModel
struct AssertAtDelivery {
    @Linked var relay = RoomBeforeCall()
    @Action mutating func submit() throws { try $relay.send(.post) }
}

@TLAModel
struct MailRecipient {
    private(set) var order: [Int] = []
    @Action mutating func record(@In(1...4) _ value: Int) { order.append(value) }
}

@TLAModel
struct ForwardingClerk {
    @Linked var sink: MailRecipient
    @Action mutating func post(@In(1...4) _ value: Int) throws {
        try $sink.send(.record(value: value))
    }
}

@TLAModel
struct InterleavedDeliveries {
    @Linked(capacity: 4) var sink = MailRecipient()
    @Owned private(set) var left = ForwardingClerk(sink: \Self.$sink)
    @Owned private(set) var right = ForwardingClerk(sink: \Self.$sink)
    private(set) var posted = false
    @Action mutating func post() throws {
        try #when(!posted)
        try right.post(1)
        try $sink.send(.record(value: 2))
        try left.post(3)
        try right.post(4)
        posted = true
    }
}

@TLAModel
struct OwnedRoom {
    @Owned private(set) var hall = RoomHall()
    @Owned private(set) var entry = RoomBeforeCall()

    @Action mutating func ring() { hall.ring() }
    @Action mutating func post() throws { try entry.post() }
}

@TLAModel
struct RoomChime {
    @Outputs enum Output: Hashable, Sendable { case wake }

    @Process private static func submit() async throws {
        try await first()
        try await second()
    }

    @Step private mutating func first() { outputs.wake() }
    @Step private mutating func second() { outputs.wake() }
}

@TLAModel
struct SiblingRoom {
    @Owned private(set) var chime = RoomChime()
    @Owned private(set) var entry = RoomBeforeCall()

    @Outputs(of: \Self.chime)
    private mutating func got(_ event: RoomChime.Output) throws {
        switch event {
        case .wake: try entry.post()
        }
    }
}

@Fair @TLAModel
struct MissingSender {
    @Linked var sink: RoomSink
    private(set) var value: Int = [13][1]
    @Invariant var nonnegative: Bool { value >= 0 }

    @Process private static func run() async throws { try await finish() }
    @Step private mutating func finish() { value = 1 }

    @Action mutating func post() throws { try $sink.send(.accept) }
}

@TLAModel
struct EmptySenderFamily {
    @Linked var sink = RoomSink()
    @Linked var senders: [MemberID<MissingSender>: MissingSender] = [:]

    @Action mutating func add(_ id: MemberID<MissingSender>) throws {
        try #when($senders[id] == nil)
        $senders.insert(MissingSender(sink: \Self.$sink), forKey: id)
    }
}
