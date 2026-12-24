import SwiftTLA
import SwiftTLAMacros

/// Case A3. The holder's `@Outputs(of:)` method passes the member's output on as its own output, then refuses
/// (`#when` after the emit). Are the outputs said before the refusal dropped, as the check drops the whole step?
@TLAModel
public struct A3Ticker {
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
public struct A3Holder {
    @Outputs public enum Output: Hashable, Sendable { case relayed }
    @Owned public private(set) var t = A3Ticker()
    public private(set) var open = false
    public private(set) var heard = 0

    public init() {}

    @Action public mutating func openUp() throws {
        try #when(!open)
        open = true
    }

    @Outputs(of: \Self.t)
    private mutating func ticked(_ output: A3Ticker.Output) throws {
        outputs.relayed()
        try #when(open)
        heard += 1
    }

    @Invariant public var inSync: Bool { t.n == heard }
}
