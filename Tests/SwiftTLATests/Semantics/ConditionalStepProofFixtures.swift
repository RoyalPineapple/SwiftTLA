import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum ConditionalStepProofModel {
    @_FixtureState struct State {
        var chooseFirst: Bool
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case choose
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ConditionalStepProofModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                chooseFirst: .oneOf(SetExpr<Bool>.literal(false, true)))
            Algorithm("algorithm", label: "ConditionalStepProofModel", fairness: .weak) {
                Do(Action.choose) {
                    Assign(state.chooseFirst, to: !state.chooseFirst)
                    If(state.chooseFirst) {
                        Assign(state.value, to: 1)
                    } else: {
                        Assign(state.value, to: 2)
                    }
                }
            }
        }
    }
}
