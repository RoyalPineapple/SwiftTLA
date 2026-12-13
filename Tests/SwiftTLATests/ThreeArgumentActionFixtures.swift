import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum ThreeArgumentActionModel {
    struct State {
        var value: Int = 0
    }

    enum Action: Hashable, Sendable {
        case transfer(source: Int, destination: Int, amount: Int)
        case blocked(source: Int, admitted: Bool)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.Label.transfer, over: Set<Int>([2]), Set<Int>([10, 20]), Set<Int>([100, 200, 300])) {
                source, destination, amount in
                Guard(state.value == 0)
                Assign(state.value, to: amount - destination + source)
            }
            Do(Action.Label.blocked, over: Set<Int>([2]), Set<Bool>([])) { source, admitted in
                Guard(admitted)
                Assign(state.value, to: source)
            }
        }
    }
}
