import SwiftTLA
import SwiftTLAMacros

// H8 (soundness review of 710 on main): `go` calls an owned member whose `@Outputs(of:)` handler sends on the linked
// `svc` for one output only. The step's most sends count that handler's send, so `go(f: false)` too waits for room
// for both output occurrences. After one ping the remaining slot cannot admit another call.

@TLAModel
struct H8_Svc {
    private(set) var pings = 0
    @Action mutating func ping() { pings += 1 }
}

@TLAModel
struct H8_Member {
    @Outputs enum Output: Hashable, Sendable { case a, b, c }
    private(set) var count = 0
    @Action mutating func run(f: Bool) {
        outputs.a()
        if f { outputs.b() } else { outputs.c() }
        count += 1
    }
}

@TLAModel
struct H8 {
    @Linked(capacity: 2) var svc = H8_Svc()
    @Owned private(set) var m = H8_Member()
    private(set) var log = 0
    private(set) var calls = 0
    @Action mutating func go(@In([false, true]) f: Bool) throws {
        try #when(calls < 2)
        m.run(f: f)
        calls += 1
    }
    @Outputs(of: \Self.m)
    private mutating func heard(_ output: H8_Member.Output) throws {
        switch output {
        case .a: log = (log * 10 + 1) % 10000
        case .b: log = (log * 10 + 2) % 10000; try $svc.send(.ping)
        case .c: log = (log * 10 + 3) % 10000
        }
    }
}

// D8 (soundness review of merge2): `D8_Top` sends `go` to its linked `mid`, whose `go` calls the same owned member as
// H8. `mid`'s step reserves the gate's count on its own link, 2, so a delivered `go` is never refused: TLC's export finds
// 22 states and no violation.

@TLAModel
struct D8_Mid {
    @Linked(capacity: 2) var svc = H8_Svc()
    @Owned private(set) var m = H8_Member()
    private(set) var log = 0
    @Action mutating func go(f: Bool) throws {
        m.run(f: f)
    }
    @Outputs(of: \Self.m)
    private mutating func heard(_ output: H8_Member.Output) throws {
        switch output {
        case .a: log = (log * 10 + 1) % 10000
        case .b: log = (log * 10 + 2) % 10000; try $svc.send(.ping)
        case .c: log = (log * 10 + 3) % 10000
        }
    }
}

@TLAModel
struct D8_Top {
    @Linked(capacity: 2) var mid = D8_Mid()
    private(set) var calls = 0
    @Action mutating func go(@In([false, true]) f: Bool) throws {
        try #when(calls < 2)
        calls += 1
        try $mid.send(.go(f: f))
    }
}

/// An action whose name needs backticks: the gate's count is found by the name the machine asks with, `repeat`.
@TLAModel
struct H8_Repeat {
    @Linked var svc = H8_Svc()
    private(set) var n = 0
    @Action mutating func `repeat`() throws {
        try #when(n < 1)
        n += 1
        try $svc.send(.ping)
    }
}

@TLAModel
struct HandlerTurnReservation {
    @Linked(capacity: 2) var svc = H8_Svc()
    @Owned private(set) var worker = H8_Member()

    @Process private static func run() async throws {
        try await fill()
        try await quiet()
    }

    @Step private mutating func fill() { worker.run(f: true) }
    @Step private mutating func quiet() { worker.run(f: false) }

    @Outputs(of: \Self.worker)
    private mutating func heard(_ output: H8_Member.Output) throws {
        switch output {
        case .b: try $svc.send(.ping)
        case .a: break
        case .c: break
        }
    }
}

/// Two output occurrences reserve two slots even if this call sends no pings.
@TLAModel
struct UndersizedHandler {
    @Linked(capacity: 1) var svc = H8_Svc()
    @Owned private(set) var worker = H8_Member()

    @Action mutating func quiet() { worker.run(f: false) }

    @Outputs(of: \Self.worker)
    private mutating func heard(_ output: H8_Member.Output) throws {
        switch output {
        case .b: try $svc.send(.ping)
        case .a: break
        case .c: break
        }
    }

    @Invariant var neverStarted: Bool { worker.count == 0 }
}

@TLAModel
struct H8_Relay {
    @Linked var left: H8_Svc
    @Linked var right: H8_Svc
    @Linked(capacity: 2) var emitter = H8_Member()

    @Action mutating func go() throws { try $emitter.send(.run(f: true)) }

    @Outputs(of: \Self.$emitter)
    private mutating func heard(_ output: H8_Member.Output) throws {
        switch output {
        case .a: try $left.send(.ping)
        case .b: try $right.send(.ping)
        case .c: break
        }
        try $left.send(.ping)
    }
}

@TLAModel
struct H8_Aliased {
    @Linked(capacity: 3) var sink = H8_Svc()
    @Linked var relay = H8_Relay(left: \Self.$sink, right: \Self.$sink)
    private(set) var started = false

    @Action mutating func start() throws {
        try #when(!started)
        started = true
        try $sink.send(.ping)
        try $sink.send(.ping)
        try $relay.send(.go)
    }
}
