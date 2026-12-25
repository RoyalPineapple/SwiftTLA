import SwiftTLA
import SwiftTLAMacros

/// Two counters climb in either order, and the constraint turns away every state whose total reaches three.
/// Four states are turned away; (1, 2) and (2, 1) each arrive from two predecessors.
@TLAModel
struct RememberedExclusionGrid {
    private(set) var left: Int = 0
    private(set) var right: Int = 0

    @Action mutating func stepLeft() { left += 1 }
    @Action mutating func stepRight() { right += 1 }

    @Constraint var belowThree: Bool { left + right < 3 }
    @Invariant var bounded: Bool { left + right <= 3 }
}
