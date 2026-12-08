import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum SharedTargetParameterizedModel {
    struct State {
        var value: Int = 0
    }

    enum Action: Hashable, Sendable {
        case openDoor(trigger: Int)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.Label.openDoor, over: Set<Int>([0, 1])) { trigger in
                Assign(state.value, to: 1)
            }
        }
    }
}
