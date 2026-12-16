import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum GeneratedGuardedChoiceProofModel {
    @_FixtureState struct State {
        var selected: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case choose
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedGuardedChoiceProofModel") { state in
            Do(Action.choose) {
                Guard(state.selected == 0)
                Choose(1...2) { value in
                    Assign(state.selected, to: value.expr)
                }
            }
        }
    }
}
