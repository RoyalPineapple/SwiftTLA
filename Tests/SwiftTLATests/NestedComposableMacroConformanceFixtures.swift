import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum ConstrainedParameterizedChoice {
    struct State {
        var value: Int = 0
    }

    enum Action: Hashable, Sendable {
        case choose(branch: Int)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.Label.choose, over: Set<Int>([1, 2])) { branch in
                Choose(1...3) { selected in
                    Assign(state.value, to: selected.expr)
                }
            }
            Constraint(state.value <= 2)
        }
    }
}
