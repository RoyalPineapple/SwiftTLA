import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum OrderedCallModel {
    package enum Action: String, CaseIterable, Sendable { case start, finished, procedure_copy_enter, Terminating }
    enum ProcedureStep: String, CaseIterable { case enter }
    package struct State {
        package var input = 0
        package var output = 0
    }
    package enum ProcedureName: String, CaseIterable { case copy }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "OrderedCall") { state in
            let OrderedCall = Algorithm {
                Procedure(ProcedureName.copy, parameters: Int.self) { value in
                    Do(ProcedureStep.enter) {
                        Assign(state.output, to: value.expr)
                        Return()
                    }
                }
                Do(Action.start) {
                    Assign(state.input, to: 7)
                    Call(ProcedureName.copy, with: state.input.expr)
                }
                Do(Action.finished) { Stop() }
            }
            OrderedCall
            let Complete = Validation {}
            Complete
        }
    }
}
