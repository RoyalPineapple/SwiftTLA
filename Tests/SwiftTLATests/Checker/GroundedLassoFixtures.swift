import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct GroundedLasso {
    var phase: Int = 0

    @Action("enter") mutating func enter() {
        require(phase == 0)
        phase = 1
    }

    @Action("move") mutating func move(@In(Set<Int>([1, 2])) from source: Int) {
        require(phase == source)
        phase = 3 - source
    }

    @Action("escape") mutating func escape() {
        require(phase == 2)
        phase = 3
    }

    @Fairness var progress: FairnessRule<Action> { .weak(.next, on: phase) }
    @Temporal("Escapes") var escapes: TemporalProperty { .eventually(phase == 3) }
}
