import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum PointwiseFunctionModel {
    struct State {
        var left: [Int: Int] = [1: 10, 3: 30]
        var right: [Int: Int] = [1: 2, 3: 4, 8: 8]
        var result: [Int: Int] = [:]
    }

    enum Action: String, CaseIterable, Sendable { case combine, missing }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.combine) {
                state.result.set(FunctionOperators.pointwise(state.left, state.right) { left, right in left - right })
            }
            Do(Action.missing) {
                state.result.set(FunctionOperators.pointwise(state.right, state.left) { left, right in left - right })
            }
        }
    }
}
