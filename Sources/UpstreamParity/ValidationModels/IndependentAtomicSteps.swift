import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum IndependentAtomicSteps {
    package struct State {
        package var value: Int = 0
        package var copied: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case advance
        case reset
        case choose
        case blocked
        case rollback
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.advance, when: state.value < 2) {
                Assign(state.value, to: state.value + 1)
                Assign(state.copied, to: state.value)
                Assert(state.value <= 2)
            }
            Do(Action.reset, when: state.value == 2) {
                Assign(state.value, to: 0)
                Assign(state.copied, to: state.value)
            }
            Do(Action.choose, when: state.value == 0) {
                With(IntRange(1, through: 2)) { selected in
                    Assign(state.value, to: selected)
                    Assign(state.copied, to: state.value)
                }
            }
            Do(Action.blocked, when: false) {
                Assign(state.value, to: 1 / (state.value - state.value))
            }
            Do(Action.rollback) {
                Assign(state.value, to: 42)
                Guard(state.value == 0)
                Assign(state.copied, to: state.value)
            }
            Invariant("ordered") { state.value == state.copied && state.value >= 0 && state.value <= 2 }
            let Complete = Validation {}
            Complete
        }
    }
}
