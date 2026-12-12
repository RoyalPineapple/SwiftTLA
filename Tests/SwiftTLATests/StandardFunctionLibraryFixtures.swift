import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum PointwiseFunctionModel {
    struct State {
        var left: [Int: Int] = [1: 10, 3: 30]
        var right: [Int: Int] = [1: 2, 3: 4, 8: 8]
        var result: [Int: Int] = [:]
        var image: Set<Int> = []
    }

    enum Action: String, CaseIterable, Sendable { case combine, missing, range, restrict }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.combine) {
                state.result.set(FunctionOperators.pointwise(state.left, state.right) { left, right in left - right })
            }
            Do(Action.missing) {
                state.result.set(FunctionOperators.pointwise(state.right, state.left) { left, right in left - right })
            }
            Do(Action.range) {
                state.image.set(FunctionOperators.range(state.result))
            }
            Do(Action.restrict) {
                state.result.set(FunctionOperators.restrict(state.left, Set([3])))
            }
        }
    }
}
