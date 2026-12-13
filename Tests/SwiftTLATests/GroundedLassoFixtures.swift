import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum GroundedLasso {
    struct State { var phase: Int = 0 }

    enum Action: Hashable, Sendable {
        case enter
        case move(from: Int)
        case escape
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.Label.enter, when: state.phase == 0) { state.phase.set(1) }
            Do(Action.Label.move, over: Set<Int>([1, 2])) { source in
                Guard(state.phase == source)
                state.phase.set(3 - source)
            }
            Do(Action.Label.escape, when: state.phase == 2) { state.phase.set(3) }
            WeakFairnessNext(on: state.phase)
            Eventually("Escapes", state.phase == 3)
        }
    }
}
