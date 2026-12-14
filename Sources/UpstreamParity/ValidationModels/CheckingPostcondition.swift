import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum CheckingPostconditionModel: Sendable {
    package struct State {
        package var count: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case advance
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state, scope in
            Do(Action.advance, when: state.count < 2) {
                Assign(state.count, to: state.count + 1)
            }
            Validation("Complete") {}.checkingDeadlock(false)
                .postcondition(scope.checkingDiameter == 3, name: "ExpectedDiameter")
            Validation("Rejected") {}.checkingDeadlock(false)
                .postcondition(scope.checkingDiameter == 4, name: "RejectedDiameter", expecting: .violated)
        }
    }
}
