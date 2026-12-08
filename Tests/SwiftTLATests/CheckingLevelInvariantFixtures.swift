import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum CheckingLevelInvariantModel {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CheckingLevelInvariantModel") { state, checkingScope in
            Do(Action.advance) {
                Guard(state.value < 2)
                Assign(state.value, to: state.value + 1)
            }
            Invariant("BeforeThirdState") { checkingScope.checkingLevel < 3 }
        }
    }
}
