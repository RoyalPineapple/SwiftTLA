import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum ViewIdentityCounter {
    struct State {
        var phase: Int = 0
        var history: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ViewIdentityCounter") { state, checkingScope in
            Do(Action.advance, when: state.history < 2) {
                Assign(state.phase, to: If(state.phase == 0, then: 1, else: 0))
                Assign(state.history, to: state.history + 1)
            }
            let quotient = Validation { }.viewing(state.phase)
            quotient
            let levelSensitive = Validation { }.viewing(Pair.literal(state.phase, checkingScope.checkingLevel))
            levelSensitive
        }
    }
}
