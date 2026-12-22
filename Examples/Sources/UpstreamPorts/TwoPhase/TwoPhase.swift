// The two-phase handshake coordinates a producer and a consumer.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/TwoPhase/TwoPhase.tla
// MCTwoPhase.tla instantiates XInit and XAct so that x starts at 0 and never changes.

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct TwoPhaseModel {
    private(set) package var p = 0
    private(set) package var c = 0
    private(set) package var x = 0

    @TLAName("ProducerStep") @Action mutating func produce() throws {
        try #when(p == c)
        p = (p + 1) % 2
    }

    @TLAName("ConsumerStep") @Action mutating func consume() throws {
        try #when(p != c)
        c = (c + 1) % 2
    }

    @TLAName("Inv") @Invariant var inv: Bool {
        Set([0, 1]).contains(p) && Set([0, 1]).contains(c)
    }
}
