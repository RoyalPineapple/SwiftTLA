import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ExcludedInitialClaim {
    private(set) var x = 1

    @Constraint var admitted: Bool { x == 0 }

    @Action mutating func stay() { x = 1 }

    @TLAName("AlwaysSafe") @Temporal var alwaysSafe: TemporalProperty { .always(x == 0) }
}
