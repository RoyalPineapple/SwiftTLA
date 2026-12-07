import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum AdditionAssignmentModel {
    struct State {
        var value: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                value: .oneOf(IntRange(0, through: 1)))
            let counter = Algorithm {
                Do(Action.advance) {
                    state.value += 1
                    state.value += 9_223_372_036_854_775_807 - 3 + state.value * 2
                }
            }
            counter
        }
    }
}
