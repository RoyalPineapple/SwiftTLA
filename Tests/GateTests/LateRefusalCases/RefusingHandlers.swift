import SwiftTLA
import SwiftTLAMacros

// Cases from the soundness review of the in-place step (project files soundness/review-inplace). A holder's
// `@Outputs(of:)` method that refuses runs after its member has written, so each is a compile error.

/// A member whose turn the holder arms, and whose output the holder takes only once it is open.
@TLAModel
struct RefusedTicker {
    @Outputs enum Output: Hashable, Sendable { case tick }
    private(set) var armed = false
    private(set) var n = 0

    @Action mutating func arm() throws {
        try #when(!armed)
        armed = true
    }

    @Process private static func run() async throws {
        try await tick()
    }

    @Step private mutating func tick() throws {
        try #when(armed)
        n += 1
        outputs.tick()
    }
}

@TLAModel
struct RefusedTickerHolder {
    @Owned private(set) var t = RefusedTicker()
    private(set) var open = false
    private(set) var heard = 0

    @Action mutating func go() throws {
        try t.arm()
    }

    @Action mutating func openUp() throws {
        try #when(!open)
        open = true
    }

    @Outputs(of: \Self.t)
    private mutating func ticked(_ output: RefusedTicker.Output) throws {
        try #when(open)
        heard += 1
    }

    @Invariant var inSync: Bool { t.n == heard }
}

/// A holder input that calls a member whose output the holder refuses until it is open.
@TLAModel
struct RefusedBell {
    @Outputs enum Output: Hashable, Sendable { case rang }
    private(set) var rings = 0

    @Action mutating func ring() throws {
        try #when(rings < 2)
        rings += 1
        outputs.rang()
    }
}

@TLAModel
struct RefusedBellHolder {
    @Owned private(set) var bell = RefusedBell()
    private(set) var open = false
    private(set) var heard = 0

    @Action mutating func ringIt() throws {
        try bell.ring()
    }

    @Action mutating func openUp() throws {
        try #when(!open)
        open = true
    }

    @Outputs(of: \Self.bell)
    private mutating func rang(_ output: RefusedBell.Output) throws {
        try #when(open)
        heard += 1
    }

    @Invariant var inSync: Bool { bell.rings == heard }
}

/// A member turn that picks, and a holder that takes only one of the picks.
@TLAModel
struct PickingMember {
    @Outputs enum Output: Hashable, Sendable { case picked(value: Int) }
    private(set) var last = 0

    @Process private static func run() async throws {
        try await pick()
    }

    @Step private mutating func pick() throws {
        let bit = try #oneOf(1...2)
        last = bit
        outputs.picked(value: bit)
    }
}

@TLAModel
struct PickingHolder {
    @Owned private(set) var p = PickingMember()
    private(set) var got = 0

    @Outputs(of: \Self.p)
    private mutating func picked(_ output: PickingMember.Output) throws {
        switch output {
        case .picked(let value):
            try #when(value == 1)
            got = value
        }
    }

    @Invariant var agrees: Bool { got == 0 || got == p.last }
}

/// Recheck case I (R5): `a`'s output method has no `try`, but it calls `b`, whose output method refuses until open. So
/// `a`'s turn writes `a`, then `b`, then is refused.
@TLAModel
struct ChainWorker {
    @Outputs enum Output: Hashable, Sendable { case worked }
    private(set) var armed = false
    private(set) var n = 0

    @Action mutating func arm() throws {
        try #when(!armed)
        armed = true
    }

    @Process private static func run() async throws {
        try await work()
    }

    @Step private mutating func work() throws {
        try #when(armed)
        n += 1
        outputs.worked()
    }
}

@TLAModel
struct ChainCounter {
    @Outputs enum Output: Hashable, Sendable { case bumped }
    private(set) var m = 0

    @Action mutating func bump() {
        m += 1
        outputs.bumped()
    }
}

@TLAModel
struct ChainHolder {
    @Owned private(set) var a = ChainWorker()
    @Owned private(set) var b = ChainCounter()
    private(set) var open = false
    private(set) var heard = 0

    @Action mutating func go() throws {
        try a.arm()
    }

    @Action mutating func openUp() throws {
        try #when(!open)
        open = true
    }

    @Outputs(of: \Self.a)
    private mutating func aWorked(_ output: ChainWorker.Output) {
        b.bump()
    }

    @Outputs(of: \Self.b)
    private mutating func bBumped(_ output: ChainCounter.Output) throws {
        try #when(open)
        heard += 1
    }

    @Invariant var inSync: Bool { b.m == heard && a.n == b.m }
}

