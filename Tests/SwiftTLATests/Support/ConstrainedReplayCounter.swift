import SwiftTLA
import SwiftTLAMacros

/// `probe` leaves zero for one and is excluded by the action constraint; `advance` leaves zero for two and is kept.
/// `finish` has two arms at distinct source locations that reach the same successor, so the checker records one
/// retained and one coalesced yield for that step.
@TLAModel
struct ConstrainedReplayCounter {
    private(set) var value = 0

    @Action mutating func probe() throws {
        try #when(value == 0)
        value = 1
    }

    @Action mutating func advance() throws {
        try #when(value == 0)
        value = 2
    }

    @Action mutating func finish() throws {
        try #when(value == 2)
        let arm = try #oneOf(1...2)
        if arm == 1 {
            value = 3
        } else {
            value = 3
        }
    }

    @ActionConstraint func allowed(next: Self) -> Bool { value > 0 || next.value == 2 }

    @TLAName("Safe") @Invariant var safe: Bool { value < 3 }
}
