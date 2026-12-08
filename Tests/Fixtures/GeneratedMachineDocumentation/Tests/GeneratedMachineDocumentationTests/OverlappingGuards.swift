import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum OverlappingGuards {
    struct State {
        var value: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                value: .oneOf(IntRange(0, through: 2)))
            let choices = Algorithm {
                Do(Action.pick) {
                    Either {
                        When(state.value == 0) { Assign(state.value, to: 3) }
                        When(state.value < 2) { Assign(state.value, to: 4) }
                        When(state.value == 1, 1 / state.value > 0) { Assign(state.value, to: 5) }
                    }
                }
            }
            choices
        }
    }
}
