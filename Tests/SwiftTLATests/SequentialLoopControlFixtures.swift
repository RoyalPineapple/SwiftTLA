import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum GuardedEndlessLoop {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GuardedEndlessLoop") { state in
            let loop = Algorithm(label: "Loop") {
                While(Action.advance, true) {
                    Guard(state.value < 1)
                    Assign(state.value, to: state.value + 1)
                }
            }
            loop
        }
    }
}

@TLAModel
enum FinishingLoop {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "FinishingLoop") { state in
            let loop = Algorithm(label: "Loop") {
                While(Action.advance, state.value < 1) {
                    Assign(state.value, to: state.value + 1)
                }
            }
            loop
        }
    }
}
