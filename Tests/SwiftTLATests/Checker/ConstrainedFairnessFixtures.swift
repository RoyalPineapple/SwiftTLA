import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ConstrainedFairIncrement {
    var x: Int = 0

    @Action("inc", fairness: .weak) mutating func inc() {
        x += 1
    }

    @Constraint var withinLimit: Bool { x <= 2 }
    @Temporal("negative") var negative: TemporalProperty { .always(x < 0) }
    @Temporal("eventuallyHundred") var eventuallyHundred: TemporalProperty { .eventually(x == 100) }
}
