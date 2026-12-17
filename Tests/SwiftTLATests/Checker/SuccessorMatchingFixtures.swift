import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// `fork` has two results. Their state fields are equal and only the next step differs.
@TLAModel(.fixture)
enum HiddenRouteChoice {
    @_FixtureState struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case fork, left, right
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Algorithm("route") {
                Do(Action.fork) {
                    Either { Goto(Action.left) } or: { Goto(Action.right) }
                }
                Do(Action.left) {
                    state.value.set(1)
                    Goto(Action.fork)
                }
                Do(Action.right) {
                    state.value.set(2)
                    Goto(Action.fork)
                }
            }
        }
    }
}

/// The second arm reads a checking register, which an application call does not have.
@TLAModel(.fixture)
enum RegisterInLaterArm {
    @_FixtureState struct State {
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state, checking in
            let visits = checking.checkingRegister(as: Int.self, initial: 0)
            Do(Action.pick) {
                Either {
                    When(state.result == 0) { state.result.set(6) }
                    When(visits == 0) { state.result.set(7) }
                }
            }
        }
    }
}

@TLAModel
struct DivisionBesideMatch {
    var divisor: Int = 0
    var result: Int = 0

    @Action("matchFirst") mutating func matchFirst() {
        let branch = oneOf(1...2)
        if branch == 1 {
            result = 6
        } else {
            result = 1 / divisor
        }
    }

    @Action("failFirst") mutating func failFirst() {
        let branch = oneOf(1...2)
        if branch == 1 {
            result = 1 / divisor
        } else {
            result = 6
        }
    }
}
