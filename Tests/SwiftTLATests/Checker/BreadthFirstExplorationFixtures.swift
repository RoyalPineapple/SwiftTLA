import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum ConvergingFrontiers {
    @_FixtureState struct State {
        var node: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ConvergingFrontiers") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                node: .oneOf(SetExpr<Int>.literal(1, 3)))
            Algorithm("convergingFrontiers", label: "ConvergingFrontiers") {
                While(Action.advance, true) {
                    Guard(state.node <= 128)
                    If(state.node == 3 || state.node == 128) {
                        Assign(state.node, to: 256)
                    } else: {
                        Choose(0...1) { branch in
                            Assign(state.node, to: state.node * 2 + branch)
                        }
                    }
                }
            }
        }
    }
}
