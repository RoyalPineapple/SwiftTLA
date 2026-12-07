import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum ThreeArgumentActionModel {
    struct State {
        var value: Int = 0
    }

    enum Action: Hashable, Sendable {
        case transfer(source: Int, destination: Int, amount: Int)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.Label.transfer, over: Set<Int>([1, 2]), Set<Int>([10, 20]), Set<Int>([100, 200])) {
                source, destination, amount in
                Guard(state.value == 0)
                Assign(state.value, to: source + destination + amount)
            }
        }
    }
}
