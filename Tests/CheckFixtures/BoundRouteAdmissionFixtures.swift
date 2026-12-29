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
