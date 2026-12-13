// The two-phase handshake coordinates a producer and a consumer.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/TwoPhase/TwoPhase.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/TwoPhase/MCTwoPhase.tla
@TLAModel
package enum TwoPhaseModel {
    package struct State {
        package var p = 0
        package var c = 0
        package var x = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case produce = "ProducerStep"
        case consume = "ConsumerStep"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "TwoPhase") { state in

            Do(Action.produce, when: state.p == state.c) {
                state.p.set((state.p + 1).modulo(2))
                state.x.set(state.x)
            }
            Do(Action.consume, when: state.p != state.c) {
                state.c.set((state.c + 1).modulo(2))
                state.x.set(state.x)
            }

            Invariant("Inv") {
                let phases = SetExpr<Int>.literal(0, 1)
                phases.contains(state.p)
                phases.contains(state.c)
            }
        }
    }
}

package enum TwoPhaseChecks {
    package typealias Run = TwoPhaseModel.Machine.ValidationScenario

    package static let mcTwoPhase = Run.run("MCTwoPhase",
        checking: [.Inv])

    package static let scenarios = [mcTwoPhase]
}
