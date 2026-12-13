import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum BranchwiseConjunctionFailureOrderModel: Sendable {
    package struct State {
        package var divisor: Int
        package var modulus: Int
        package var selected: Int = -1
        package var result: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case pick
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "BranchwiseConjunctionFailureOrderModel") { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                divisor: .oneOf(IntRange(0, through: 1)),
                modulus: .oneOf(Set<Int>([-1, 0, 1, 2])))

            Do(Action.pick) {
                Either {
                    Assign(state.selected, to: 0)
                } or: {
                    Assign(state.selected, to: 1.modulo(state.modulus))
                }
                Assign(state.result, to: 1.integerDivided(by: state.divisor))
            }
            let selectionFloor = Invariant("SelectionFloor") { state.selected >= -1 }
            let resultNonnegative = Invariant("ResultNonnegative") { state.result >= 0 }
            let divisorNonnegative = Invariant("DivisorNonnegative") { state.divisor >= 0 }
            selectionFloor
            resultNonnegative
            divisorNonnegative
            let Selected = Validation {}.checking(only: [selectionFloor, resultNonnegative]).checkingDeadlock(false)
            Selected
        }
    }
}
