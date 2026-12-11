import SwiftTLA
import SwiftTLAMacros

/// A binder of each kind the syntax parser names itself, and two authored arms: a mapped sequence,
/// a `With` selection, a saved step value, a `Select` over `$0`, and `Either` arms.
@TLAModel
enum SourceLayoutModel {
    struct State {
        var position: Int = 0
        var total: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case adjust
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Assume(SequenceMapping(length: 2) { index in index.expr * 2 } == [2, 4])
            let sourceLayoutModel = Algorithm(label: "SourceLayoutModel") {
                Do(Action.advance) {
                    With(IntRange(1, through: 2)) { selected in
                        let doubled = selected.expr + selected.expr
                        Assign(state.position, to: Select(from: Set<Int>([1, 2, 3, 4])) { $0.expr <= doubled })
                    }
                }
                Do(Action.adjust) {
                    Either {
                        When(state.total < 3) { Assign(state.total, to: state.total + 1) }
                        When(state.total > 0) { Assign(state.total, to: state.total - 1) }
                    }
                }
            }
            let bounded = Validation {}.checkingDeadlock(false)
            sourceLayoutModel
            bounded
        }
    }
}
