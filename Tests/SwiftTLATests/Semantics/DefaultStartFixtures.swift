import SwiftTLA
import SwiftTLAMacros

/// Starts anywhere in 1...3; `initial` prefers 3 for `init(configuredWith:)` without narrowing the starts a check explores.
@TLAModel
struct CounterWithDefault {
    private(set) var count: Int = #anyOf(1...3)
    private(set) var enabled = true

    static var initial: Self { .init(count: 2 + 1) }

    @Action mutating func stay() throws { try #when(true) }
}

/// One fixed start; `initial` names the same state, so it changes neither the starts nor the export.
@TLAModel
struct CounterWithFixedStart {
    private(set) var count: Int = 4

    static var initial: Self { .init(count: 4) }

    @Action mutating func stay() throws { try #when(true) }
}
