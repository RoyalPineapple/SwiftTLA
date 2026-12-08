import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum RecursiveStep {
    package struct State {
        package var total: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case compute
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.compute, when: state.total == 0) {
                Assign(state.total, to: LetRec("SumTo", over: IntRange(0, through: 4), taking: Int.self,
                    { (sum: LocalRecursion<Int, Int>, number: WithValue<Int>) in
                        If(number == 0, then: 0, else: number.expr + sum(number.expr - 1))
                    }, in: { sum in sum(4) }))
            }
            Reachable("computed") { state.total == 10 }
            let Complete = Validation {}.expectDeadlock(.violated)
            Complete
        }
    }
}
