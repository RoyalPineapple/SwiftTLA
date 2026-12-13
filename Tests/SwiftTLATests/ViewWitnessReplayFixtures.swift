import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum ViewLassoCounter {
    struct State {
        var phase: Int = 0
        var history: Int = 0
    }

    enum Action: String, CaseIterable, Sendable { case advance }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            let advance = Do(Action.advance, when: state.history < 2) {
                state.phase.set(1 - state.phase)
                state.history.set(state.history + 1)
            }
            advance
            WeakFairness(advance, on: state.history)
            Eventually("reachesEnd", state.history == 2)
            Reachable("atEnd") { state.history == 2 }
            Reachable("atMiddle") { state.history == 1 }
            Invariant("beforeEnd") { state.history < 2 }
            StateView("phaseOnly", state.phase)
            StateView("includingHistory", state.history)
        }
    }
}

@TLAModel
enum RepeatableViewedCycle {
    struct State {
        var phase: Int = 0
        var history: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case abandon
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            let advance = Do(Action.advance, when: state.history < 2) {
                state.phase.set(1 - state.phase)
                state.history.set(1 - state.history)
            }
            advance
            Do(Action.abandon, when: state.history == 1) {
                state.phase.set(0)
                state.history.set(2)
            }
            WeakFairness(advance, on: state.history)
            Eventually("reachesEnd", state.history == 2)
            StateView("phaseOnly", state.phase)
        }
    }
}
