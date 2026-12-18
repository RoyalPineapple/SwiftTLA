import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct GroundedLasso {
    private(set) var phase: Int = 0

    @Action mutating func enter() throws {
        try #when(phase == 0)
        phase = 1
    }

    @Action mutating func move(@In(Set<Int>([1, 2])) from source: Int) throws {
        try #when(phase == source)
        phase = 3 - source
    }

    @Action mutating func escape() throws {
        try #when(phase == 2)
        phase = 3
    }

    @Fairness var progress: FairnessRule<Action> { .weak(.next, on: phase) }
    @TLAName("Escapes") @Temporal var escapes: TemporalProperty { .eventually(phase == 3) }
}
