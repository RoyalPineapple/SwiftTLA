import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum GeneratedScalarConditionalProofModel {
    package struct State {
        package var left: Int
        package var right: Int = 3
        package var selected: Bool = false
    }

    package enum Action: String, CaseIterable, Sendable {
        case choose
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedScalarConditionalProofModel") { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                left: .oneOf(SetExpr<Int>.literal(2, 4)))

            Do(Action.choose) {
                If(state.left < state.right) {
                    Assign(state.selected, to: true)
                } else: {
                    Assign(state.selected, to: false)
                }
            }
        }
    }
}
