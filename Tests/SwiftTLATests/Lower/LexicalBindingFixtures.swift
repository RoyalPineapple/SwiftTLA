import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum SavedValuesMachine {
    @_FixtureState struct State {
        var value: Int = 1
        var result: Int = 0
        var valid: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case save
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SavedValues") { state in
            Algorithm("save", label: "Save") {
                Do(Action.save) {
                    let first = state.value
                    let second = first + 1
                    let third = second + 1
                    Let(third == 3) { matches in
                        Assign(state.value, to: 9)
                        Assign(state.result, to: first * 100 + second * 10 + third)
                        Assign(state.valid, to: matches)
                        Stop()
                    }
                }
            }
        }
    }
}
