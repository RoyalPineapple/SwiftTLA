import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ConstrainedFairIncrement {
    private(set) var x: Int = 0

    @Fair @Action("inc") mutating func inc() {
        x += 1
    }

    @Constraint var withinLimit: Bool { x <= 2 }
    @Temporal("negative") var negative: TemporalProperty { .always(x < 0) }
    @Temporal("eventuallyHundred") var eventuallyHundred: TemporalProperty { .eventually(x == 100) }
}
