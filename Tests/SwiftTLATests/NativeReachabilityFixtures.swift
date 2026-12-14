import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum BranchingControl {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case enter
        case choose
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "BranchingControl") { state in
            Algorithm("branchingControl", label: "BranchingControl") {

                Invariant("AtMostOne") { state.value <= 1 }
                Do(Action.enter) { Goto(Action.choose) }
                Do(Action.choose) {
                    Choose(1...2) { choice in Assign(state.value, to: choice) }
                }
            }
        }
    }
}

@TLAModel
enum BlockedControl {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case wait
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "BlockedControl") { state in
            Algorithm("blockedControl", label: "BlockedControl") {
                Do(Action.wait, when: state.value == 1) {
                    Assign(state.value, to: 2)
                }
            }
        }
    }
}

@TLAModel
enum InvalidAssumption {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "InvalidAssumption") { state in
            Assume(false)
            Algorithm("invalidAssumption", label: "InvalidAssumption") {
                Do(Action.advance) { Assign(state.value, to: 1) }
            }
        }
    }
}
