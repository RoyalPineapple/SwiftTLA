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
