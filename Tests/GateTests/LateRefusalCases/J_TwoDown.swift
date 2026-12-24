import SwiftTLA
import SwiftTLAMacros

/// Recheck case J. The refusing handler is two levels down: `JMid`'s handler of `inner` refuses until `JMid` is opened.
/// `JOuter.poke` calls `mid.poke`, which calls `inner.ring`, which writes and says `rang`. `JOuter`'s own handlers
/// do not refuse (it has none), so its token rule sees nothing.
@TLAModel
public struct JInner {
    @Outputs public enum Output: Hashable, Sendable { case rang }
    public private(set) var rings = 0

    @Action public mutating func ring() throws {
        try #when(rings < 2)
        rings += 1
        outputs.rang()
    }
}

@TLAModel
public struct JMid {
    @Owned public private(set) var inner = JInner()
    public private(set) var open = false
    public private(set) var seen = 0

    public init() {}

    @Action public mutating func poke() throws {
        try inner.ring()
    }

    @Action public mutating func openUp() throws {
        try #when(!open)
        open = true
    }

    @Outputs(of: \Self.inner)
    private mutating func rang(_ output: JInner.Output) throws {
        try #when(open)
        seen += 1
    }
}

@TLAModel
public struct JOuter {
    @Owned public private(set) var mid = JMid()
    public private(set) var pokes = 0

    public init() {}

    @Action public mutating func poke() throws {
        try mid.poke()
        pokes += 1
    }

    @Action public mutating func openMid() throws {
        try mid.openUp()
    }

    @Invariant public var inSync: Bool { mid.inner.rings == mid.seen }
}
