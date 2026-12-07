import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum DependentInitializationOutputProofModel {
    struct State {
        var seed: Int
        var choice: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case finish
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "DependentInitializationOutputProofModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                seed: .oneOf(IntRange(0, through: 1)),
                choice: .oneOf(If(State.initial(\.seed) == 0,
                    then: SetExpr<Int>.literal(0),
                    else: SetExpr<Int>.literal(0, 1))))
            let proof = Algorithm(label: "DependentInitializationOutputProofModel") {
                Do(Action.finish) {
                    Assign(state.choice, to: state.choice)
                    Stop()
                }
            }
            proof
        }
    }
}
