import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ConstrainedFairIncrement {
    private(set) var x: Int = 0

    @Fair @Action mutating func inc() {
        x += 1
    }

    @Constraint var withinLimit: Bool { x <= 2 }
    @Temporal var negative: TemporalProperty { .always(x < 0) }
    @Temporal var eventuallyHundred: TemporalProperty { .eventually(x == 100) }
}
