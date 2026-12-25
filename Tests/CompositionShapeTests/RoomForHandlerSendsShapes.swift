import SwiftTLA
import SwiftTLAMacros

// H8 (soundness review of 710 on main): `go` calls an owned member whose `@Outputs(of:)` handler sends on the linked
// `svc` for one output only. The step's most sends count that handler's send, so `go(f: false)` too waits for room
// for one message: TLC's export finds 10 states (RoomForHandlerSendsTests).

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
    @Linked var svc = H8_Svc()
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
