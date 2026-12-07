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
            let branchingControl = Algorithm(label: "BranchingControl") {

                Invariant("AtMostOne") { state.value <= 1 }
                Do(Action.enter) { Goto(Action.choose) }
                Do(Action.choose) {
                    Choose(1...2) { choice in Assign(state.value, to: choice) }
                }
            }
            branchingControl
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
            let blockedControl = Algorithm(label: "BlockedControl") {
                Do(Action.wait, when: state.value == 1) {
                    Assign(state.value, to: 2)
                }
            }
            blockedControl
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
            let invalidAssumption = Algorithm(label: "InvalidAssumption") {
                Do(Action.advance) { Assign(state.value, to: 1) }
            }
            invalidAssumption
        }
    }
}
