import SwiftTLA
import SwiftTLAMacros

/// Case A. A member's process turn writes and says `tick`; the holder's `@Outputs(of:)` method refuses it with a
/// payload-independent `#when` until the holder is opened. The check: the turn is not enabled while closed.
@TLAModel
public struct ATicker {
    @Outputs public enum Output: Hashable, Sendable { case tick }
    public private(set) var n = 0

    @Process private static func run() async throws {
        try await tick()
    }

    @Step private mutating func tick() {
        n += 1
        outputs.tick()
    }
}

@TLAModel
public struct AHolder {
    @Owned public private(set) var t = ATicker()
    public private(set) var open = false
    public private(set) var heard = 0

    public init() {}

    @Action public mutating func openUp() throws {
        try #when(!open)
        open = true
    }

    @Outputs(of: \Self.t)
    private mutating func ticked(_ output: ATicker.Output) throws {
        try #when(open)
        heard += 1
    }

    @Invariant public var inSync: Bool { t.n == heard }
}
