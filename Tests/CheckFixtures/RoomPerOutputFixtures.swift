import SwiftTLA
import SwiftTLAMacros

// An owned call says `a`, then `b` or `c`, and the holder's handler sends one message only for `b`. A call reserves
// room for what its outputs really send: one message, so a link that holds one lets the step run.

@TLAModel
struct RoomPerOutputService {
    private(set) var pings = 0
    @Action mutating func ping() { pings += 1 }
}

@TLAModel
struct RoomPerOutputMember {
    @Outputs enum Output: Hashable, Sendable { case a, b, c }
    private(set) var count = 0
    @Action mutating func run(f: Bool) {
        outputs.a()
        if f { outputs.b() } else { outputs.c() }
        count += 1
    }
}

@TLAModel
struct RoomPerOutputHolder {
    @Linked var svc = RoomPerOutputService()
    @Owned private(set) var m = RoomPerOutputMember()
    private(set) var log = 0
    private(set) var calls = 0
    @Action mutating func go(@In([false, true]) f: Bool) throws {
        try #when(calls < 2)
        try m.run(f: f)
        calls += 1
    }
    @Invariant var neverCalled: Bool { calls == 0 }
    @Invariant var atMostTwoCalls: Bool { calls <= 2 }
    @Outputs(of: \Self.m)
    private mutating func heard(_ output: RoomPerOutputMember.Output) throws {
        switch output {
        case .a: log = (log * 10 + 1) % 10000
        case .b: log = (log * 10 + 2) % 10000; try $svc.send(.ping)
        case .c: log = (log * 10 + 3) % 10000
        }
    }
}

/// The same holder behind a link: its delivered `go` reserves one message too.
@TLAModel
struct RoomPerOutputTop {
    @Linked(capacity: 2) var mid = RoomPerOutputMiddle()
    private(set) var kicks = 0
    @Action mutating func kick(@In([false, true]) f: Bool) throws {
        try #when(kicks < 2)
        kicks += 1
        try $mid.send(.go(f: f))
    }
    @Invariant var neverKicked: Bool { kicks == 0 }
}

@TLAModel
struct RoomPerOutputMiddle {
    @Linked var svc = RoomPerOutputService()
    @Owned private(set) var m = RoomPerOutputMember()
    private(set) var log = 0
    @Action mutating func go(f: Bool) throws {
        try m.run(f: f)
    }
    @Outputs(of: \Self.m)
    private mutating func heard(_ output: RoomPerOutputMember.Output) throws {
        switch output {
        case .a: log = (log * 10 + 1) % 10000
        case .b: log = (log * 10 + 2) % 10000; try $svc.send(.ping)
        case .c: log = (log * 10 + 3) % 10000
        }
    }
}

// Two levels: the inner member says `x`, and the middle's handler says `b`, `c`, `b` for it. The holder sends one
// message for each `b`, so a call needs room for two, not for three.

@TLAModel
struct RoomTwoLevelInner {
    @Outputs enum Output: Hashable, Sendable { case x }
    private(set) var runs = 0
    @Action mutating func run() {
        outputs.x()
        runs += 1
    }
}

@TLAModel
struct RoomTwoLevelMiddle {
    @Outputs enum Output: Hashable, Sendable { case b, c }
    @Owned private(set) var inner = RoomTwoLevelInner()
    private(set) var runs = 0
    @Action mutating func run() throws {
        try inner.run()
        runs += 1
    }
    @Outputs(of: \Self.inner)
    private mutating func heard(_ output: RoomTwoLevelInner.Output) {
        switch output {
        case .x:
            outputs.b()
            outputs.c()
            outputs.b()
        }
    }
}

/// A link that holds two messages lets the call run.
@TLAModel
struct RoomTwoLevelHolder {
    @Linked(capacity: 2) var svc = RoomPerOutputService()
    @Owned private(set) var m = RoomTwoLevelMiddle()
    private(set) var calls = 0
    @Action mutating func go() throws {
        try #when(calls < 2)
        try m.run()
        calls += 1
    }
    @Invariant var neverCalled: Bool { calls == 0 }
    @Outputs(of: \Self.m)
    private mutating func heard(_ output: RoomTwoLevelMiddle.Output) throws {
        switch output {
        case .b: try $svc.send(.ping)
        case .c: break
        }
    }
}

@TLAModel
struct RoomTwoLevelAckService {
    @Outputs enum Output: Hashable, Sendable { case got }
    private(set) var pings = 0
    @Action mutating func ping() {
        if pings < 4 { pings += 1 }
        outputs.got()
    }
}

/// A link that holds four messages has room for two calls before the service takes a ping.
@TLAModel
struct RoomTwoLevelAckHolder {
    @Linked(capacity: 4) var svc = RoomTwoLevelAckService()
    @Owned private(set) var m = RoomTwoLevelMiddle()
    private(set) var calls = 0
    private(set) var acks = 0
    @Action mutating func go() throws {
        try #when(calls < 2)
        try m.run()
        calls += 1
    }
    @Invariant var noTwoCallsBeforeAnAck: Bool { !(calls == 2 && acks == 0) }
    @Outputs(of: \Self.m)
    private mutating func heard(_ output: RoomTwoLevelMiddle.Output) throws {
        switch output {
        case .b: try $svc.send(.ping)
        case .c: break
        }
    }
    @Outputs(of: \Self.$svc)
    private mutating func acked(_ output: RoomTwoLevelAckService.Output) {
        switch output {
        case .got: acks += 1
        }
    }
}
