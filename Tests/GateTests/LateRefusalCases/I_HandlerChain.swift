import SwiftTLA
import SwiftTLAMacros

/// Recheck case I. The handler of `a` has no `try`: it calls `b.bump()`, a non-throwing action that writes and says
/// `bumped`. The handler of `b` refuses until opened. So `a`'s turn is "not refusing" by the token rule, but in Swift it
/// writes `a`, then `b`, then `b`'s handler refuses.
@TLAModel
public struct IWorker {
    @Outputs public enum Output: Hashable, Sendable { case worked }
    public private(set) var armed = false
    public private(set) var n = 0

    @Action public mutating func arm() throws {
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
public struct ICounter {
    @Outputs public enum Output: Hashable, Sendable { case bumped }
    public private(set) var m = 0

    @Action public mutating func bump() {
        m += 1
        outputs.bumped()
    }
}

@TLAModel
public struct IHolder {
    @Owned public private(set) var a = IWorker()
    @Owned public private(set) var b = ICounter()
    public private(set) var open = false
    public private(set) var heard = 0

    public init() {}

    @Action public mutating func go() throws {
        try a.arm()
    }

    @Action public mutating func openUp() throws {
        try #when(!open)
        open = true
    }

    @Outputs(of: \Self.a)
    private mutating func aWorked(_ output: IWorker.Output) {
        b.bump()
    }

    @Outputs(of: \Self.b)
    private mutating func bBumped(_ output: ICounter.Output) throws {
        try #when(open)
        heard += 1
    }

    @Invariant public var inSync: Bool { b.m == heard }
    @Invariant public var workedOnce: Bool { a.n == b.m }
}
