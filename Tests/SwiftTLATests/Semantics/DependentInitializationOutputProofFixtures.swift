import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum DependentInitializationOutputProofModel {
    @_FixtureState struct State {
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
            Algorithm("proof", label: "DependentInitializationOutputProofModel") {
                Do(Action.finish) {
                    Assign(state.choice, to: state.choice)
                    Stop()
                }
            }
        }
    }
}
