import SwiftTLA
import SwiftTLAMacros

/// Case A2. As A, but the member's turn is armed by a holder action, so the value path (`_runOnModel`) runs the input in
/// place first and meets the refusing handler inside its loop of turns.
@TLAModel
public struct A2Ticker {
    @Outputs public enum Output: Hashable, Sendable { case tick }
    public private(set) var armed = false
    public private(set) var n = 0

    @Action public mutating func arm() throws {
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
public struct A2Holder {
    @Owned public private(set) var t = A2Ticker()
    public private(set) var open = false
    public private(set) var heard = 0

    public init() {}

    @Action public mutating func go() throws {
        try t.arm()
    }

    @Action public mutating func openUp() throws {
        try #when(!open)
        open = true
    }

    @Outputs(of: \Self.t)
    private mutating func ticked(_ output: A2Ticker.Output) throws {
        try #when(open)
        heard += 1
    }

    @Invariant public var inSync: Bool { t.n == heard }
}
