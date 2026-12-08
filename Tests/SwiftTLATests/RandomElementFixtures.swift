import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum CheckingLevelRandomElementModel {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CheckingLevelRandomElement") { state, checkingScope in
            Extends(.tlc)

            Do(Action.advance, when: RandomElement(from: IntRange(1, through: checkingScope.checkingLevel)) == 1) {
                Assign(state.value, to: state.value + 1)
            }
        }
    }
}
