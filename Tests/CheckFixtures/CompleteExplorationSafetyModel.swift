import SwiftTLA
import SwiftTLAMacros

/// Two starts: 0 deadlocks at once, 10 counts up to 13 and breaks both invariants on the way.
@TLAName("CompleteSafety") @TLAModel
struct CompleteExplorationSafetyModel {
    private(set) var value: Int = #anyOf(Set<Int>([0, 10]))

    @Action mutating func advance() throws {
        try #when(value >= 10 && value < 13)
        value += 1
    }

    @Invariant var belowEleven: Bool { value < 11 }
    @Invariant var belowThirteen: Bool { value < 13 }
}
