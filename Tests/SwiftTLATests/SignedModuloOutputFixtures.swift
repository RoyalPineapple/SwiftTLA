import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum SignedModuloOutputModel: Sendable {
    struct State {
        var dividend: Int = -5
        var remainder: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case modulo
        case literalModulo
        case negativeModulo
        case zeroModulo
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
            Do(Action.zeroModulo) {
                Assign(state.remainder, to: Expr<Int>(3) % 0)
            }
        }
    }
}
