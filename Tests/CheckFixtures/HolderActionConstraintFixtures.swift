import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct HolderLatch {
    private(set) var raised = false
    @Action mutating func flip() { raised = !raised }
}

// The latch itself has no constraint. Only the holder can observe both ends here.
@TLAModel
struct HolderAdmission {
    @Owned private(set) var latch = HolderLatch()
    private(set) var touched = false

    @Action mutating func touch() { touched = true }
    @Action mutating func flip() { latch.flip() }

    @TLAName("RaiseLatch") @ActionConstraint func rises(next: Self) -> Bool {
        !latch.raised && next.latch.raised
    }
}
