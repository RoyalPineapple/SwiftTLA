import SwiftTLA
import SwiftTLAMacros

/// Recheck 2, case K. Two levels down through handlers that call members, with no `try` anywhere on the way:
/// `KOuter`'s handler of `a` calls `mid.bump()`; `KMid.bump` calls `inner.bump()`, which writes and says `bumped`;
/// `KMid`'s handler of `inner` refuses until `KMid` is opened. `KOuter` has no handler of `mid` at all.
@TLAModel
public struct KWorker {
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
public struct KInner {
    @Outputs public enum Output: Hashable, Sendable { case bumped }
    public private(set) var m = 0

    @Action public mutating func bump() {
        m += 1
        outputs.bumped()
    }
}

@TLAModel
public struct KMid {
    @Owned public private(set) var inner = KInner()
    public private(set) var open = false
    public private(set) var seen = 0

    public init() {}

    @Action public mutating func bump() {
        inner.bump()
    }

    @Action public mutating func openUp() throws {
        try #when(!open)
        open = true
    }

    @Outputs(of: \Self.inner)
    private mutating func bumped(_ output: KInner.Output) throws {
        try #when(open)
        seen += 1
    }
}

@TLAModel
public struct KOuter {
    @Owned public private(set) var a = KWorker()
    @Owned public private(set) var mid = KMid()

    public init() {}

    @Action public mutating func go() throws {
        try a.arm()
    }

    @Action public mutating func openMid() throws {
        try mid.openUp()
    }

    @Outputs(of: \Self.a)
    private mutating func aWorked(_ output: KWorker.Output) {
        mid.bump()
    }

    @Invariant public var inSync: Bool { mid.inner.m == mid.seen }
    @Invariant public var workedOnce: Bool { a.n == mid.inner.m }
}
