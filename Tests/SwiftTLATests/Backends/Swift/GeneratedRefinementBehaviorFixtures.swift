import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// A fair one-step target: `value` moves once from 0 to the configured `N`.
@TLAModel
struct FairRefinementTarget {
    let N: Int

    private(set) var value = 0

    @Fair @Action mutating func advance() throws {
        try #when(value == 0)
        value = N
    }
}

/// `stay` changes nothing, so this model can stutter forever where the fair target must advance: the full
/// refinement fails on fairness and the safety-only refinement holds.
@TLAModel
struct StutteringRefinementSource {
    let flag: Bool

    private(set) var value = 0

    @Action mutating func stay() throws {
        try #when(flag || !flag)
    }

    @Action mutating func advance() throws {
        try #when(value == 0)
        value = 1
    }

    @TLAName("Full") @Refinement
    var full: (configuration: FairRefinementTarget.Configuration, state: FairRefinementTarget.State) {
        get throws { (configuration: try .init(N: 1), state: .init(value: value)) }
    }

    @TLAName("Safety") @Refinement(behavior: .initialAndNext)
    var safety: (configuration: FairRefinementTarget.Configuration, state: FairRefinementTarget.State) {
        get throws { (configuration: try .init(N: 1), state: .init(value: value)) }
    }
}
