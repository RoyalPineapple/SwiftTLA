import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum OrderedCheckingEffects {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "OrderedCheckingEffects") { state, checkingScope in
            let visits = checkingScope.checkingRegister(as: Int.self, initial: 0)
            let observedLevel = checkingScope.checkingRegister(as: Int.self, initial: 0)

            Do(Action.advance) {
                Guard(observedLevel.set(checkingScope.checkingLevel))
                With(IntRange(1, through: 2)) { selected in
                    Guard(visits.set(visits * 10 + selected))
                    Guard(selected == 2)
                    Assign(state.value, to: visits)
                }
            }
        }
    }
}

@TLAModel
enum BranchCheckingEffects {
    struct State {
        var left: Int = 0
        var right: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "BranchCheckingEffects") { state, checkingScope in
            let visits = checkingScope.checkingRegister(as: Int.self, initial: 0)

            Do(Action.advance) {
                Either {
                    state.left.set(1)
                    state.right.set(4)
                } or: {
                    state.left.set(3)
                    state.right.set(2)
                }
                Guard(visits.set(visits * 100 + state.left * 10 + state.right))
                Guard(state.left == 3)
            }
        }
    }
}
