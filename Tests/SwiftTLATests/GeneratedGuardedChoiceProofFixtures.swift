import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum GeneratedGuardedChoiceProofModel {
    struct State {
        var selected: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case choose
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedGuardedChoiceProofModel") { state in
            let choose = Do(Action.choose) {
                Guard(state.selected == 0)
                Choose(1...2) { value in
                    Assign(state.selected, to: value.expr)
                }
            }
            choose
        }
    }
}
