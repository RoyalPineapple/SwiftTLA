import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct AdmittedLatch {
    private(set) var raised = false

    @Action mutating func flip() { raised = !raised }

    // Reject both a stationary latch and the executable return to its initial state.
    @ActionConstraint func rises(next: Self) -> Bool { !raised && next.raised }
}

@TLAModel
struct AdmissionPeer {
    private(set) var touched = false
    @Action mutating func touch() { touched = true }
}

@TLAModel
struct AdmissionPair {
    @Owned private(set) var latch = AdmittedLatch()
    @Owned private(set) var peer = AdmissionPeer()

    @Action mutating func touchPeer() { peer.touch() }
    @Action mutating func flipLatch() { latch.flip() }

    @Invariant var untouched: Bool { !peer.touched }
}

@TLAModel
struct AdmissionCabinet {
    @Owned private(set) var pair = AdmissionPair()

    @Action mutating func touchPeer() { pair.touchPeer() }
    @Action mutating func flipLatch() { pair.flipLatch() }
}
