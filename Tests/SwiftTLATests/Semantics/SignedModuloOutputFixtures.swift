import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum SignedModuloOutputModel: Sendable {
    @_FixtureState struct State {
        var dividend: Int = -5
        var remainder: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case modulo
        case literalModulo
        case negativeModulo
        case zeroModulo
        case formalModulo
        case formalLiteralModulo
        case formalNegativeModulo
        case overflowRemainder
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SignedModuloOutputModel") { state in
            Do(Action.modulo) {
                Assign(state.remainder, to: state.dividend % 2)
            }
            Do(Action.literalModulo) {
                Assign(state.remainder, to: Expr<Int>(-5) % 2)
            }
            Do(Action.negativeModulo) {
                Assign(state.remainder, to: Expr<Int>(3) % -2)
            }
            Do(Action.formalModulo) {
                Assign(state.remainder, to: state.dividend.modulo(2))
            }
            Do(Action.formalLiteralModulo) {
                Assign(state.remainder, to: Expr<Int>(-5).modulo(2))
            }
            Do(Action.formalNegativeModulo) {
                Assign(state.remainder, to: Expr<Int>(3).modulo(-2))
            }
            Do(Action.overflowRemainder) {
                Assign(state.remainder, to: Expr<Int>(Int.min) % -1)
            }
            Do(Action.zeroModulo) {
                Assign(state.remainder, to: Expr<Int>(3) % 0)
            }
        }
    }
}
