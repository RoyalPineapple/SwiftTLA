import SwiftTLA
import SwiftTLAMacros

/// One fair step from stage 0 to stage 1. Both refinements map every state to the abstract start, so the concrete step
/// is an abstract stutter: it satisfies the abstract initial predicate and next step, but not the abstract fairness.
@TLAModel
struct ConstantProjectionRefinement {
    private(set) var stage: Int = 0

    @Fair @Action mutating func advance() throws {
        try #when(stage == 0)
        stage = 1
    }

    @TLAName("Step") @Refinement(behavior: .initialAndNext)
    var step: FairRefinementTarget { FairRefinementTarget(N: 1, value: 0) }

    @TLAName("Progress") @Refinement
    var progress: FairRefinementTarget { FairRefinementTarget(N: 1, value: 0) }
}
