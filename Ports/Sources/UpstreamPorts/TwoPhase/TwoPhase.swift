// The two-phase handshake coordinates a producer and a consumer.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/TwoPhase/TwoPhase.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/TwoPhase/MCTwoPhase.tla
@TLAModel
package struct TwoPhaseModel {
    private(set) package var p = 0
    private(set) package var c = 0
    private(set) package var x = 0

    @Action("ProducerStep") mutating func produce() throws {
        try require(p == c)
        p = (p + 1) % 2
    }

    @Action("ConsumerStep") mutating func consume() throws {
        try require(p != c)
        c = (c + 1) % 2
    }

    @Invariant("Inv") var inv: Bool {
        Set([0, 1]).contains(p) && Set([0, 1]).contains(c)
    }
}

package enum TwoPhaseChecks {
    package typealias Run = TwoPhaseModel.Machine.ValidationScenario

    package static let mcTwoPhase = Run.run("MCTwoPhase",
        checking: [.Inv])

    package static let scenarios = [mcTwoPhase]
}
