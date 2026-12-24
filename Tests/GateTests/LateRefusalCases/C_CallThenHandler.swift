import SwiftTLA
import SwiftTLAMacros

/// Case C. (The gate refused a holder write before the call, and a guarded `ring`.) A holder action calls a member action that says something; the holder's
/// `@Outputs(of:)` method refuses until opened. The member wrote before the handler refuses, in Swift order.
@TLAModel
public struct CBell {
    @Outputs public enum Output: Hashable, Sendable { case rang }
    public private(set) var rings = 0

    @Action public mutating func ring() throws {
        try #when(rings < 2)
        rings += 1
        outputs.rang()
    }
}

@TLAModel
public struct CHolder {
    @Owned public private(set) var bell = CBell()
    public private(set) var open = false
    public private(set) var heard = 0

    public init() {}

    @Action public mutating func ringIt() throws {
        try bell.ring()
    }

    @Action public mutating func openUp() throws {
        try #when(!open)
        open = true
    }

    @Outputs(of: \Self.bell)
    private mutating func rang(_ output: CBell.Output) throws {
        try #when(open)
        heard += 1
    }

    @Invariant public var inSync: Bool { bell.rings == heard }
}
