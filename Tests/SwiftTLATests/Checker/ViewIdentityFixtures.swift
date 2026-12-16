import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum ViewIdentityCounter {
    @_FixtureState struct State {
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
            Validation("quotient") { }.viewing(state.phase)
            Validation("levelSensitive") { }.viewing(Pair.literal(state.phase, checkingScope.checkingLevel))
        }
    }
}
