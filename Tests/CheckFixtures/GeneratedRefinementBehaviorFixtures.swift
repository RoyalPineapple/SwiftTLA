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
    var full: FairRefinementTarget { FairRefinementTarget(N: 1, value: value) }

    @TLAName("Safety") @Refinement(behavior: .initialAndNext)
    var safety: FairRefinementTarget { FairRefinementTarget(N: 1, value: value) }
}

/// The invariant reserves the name Export would normally use for the first shifted instance.
@TLAModel
struct ShiftedRefinementSource {
    private(set) var value = 0

    @Action mutating func stay() throws { try #when(value == 0) }

    @TLAName("ShiftedSafety_target") @Invariant var bounded: Bool { value == 0 }

    @TLAName("Safety") @Refinement(behavior: .initialAndNext)
    var safety: FairRefinementTarget { FairRefinementTarget(N: 1, value: value) }

    @TLAName("ShiftedSafety") @Refinement(behavior: .initialAndNext)
    var shifted: FairRefinementTarget { FairRefinementTarget(N: 1, value: value + 1) }

    @TLAName("RepeatedSafety") @Refinement(behavior: .initialAndNext)
    var repeated: FairRefinementTarget { FairRefinementTarget(N: 1, value: value + 1) }
}
