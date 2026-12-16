import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum SignedDivisionOutputModel: Sendable {
    @_FixtureState struct State {
        var quotient: Int = 0
        var dividend: Int = 5
        var divisor: Int = -2
    }

    enum Action: String, CaseIterable, Sendable {
        case divide
        case formalDivide
        case integerDivide
        case formalLocal
        case rawLocal
        case zeroDivide
        case overflowDivide
        case stateDivide
        case helperDivide
    }

    static func signedQuotient(_ numerator: Int, by denominator: Int) -> Int {
        numerator / denominator
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SignedDivisionOutputModel") { state in
            Do(Action.divide) {
                Assign(state.quotient, to: 5 / -2)
            }
            Do(Action.formalDivide) {
                Assign(state.quotient, to: Expr<Int>(5) / -2)
            }
            Do(Action.integerDivide) {
                Assign(state.quotient, to: Expr<Int>(5).integerDivided(by: -2))
            }
            Do(Action.formalLocal) {
                let value: Expr<Int> = 5 / -2
                Assign(state.quotient, to: value)
            }
            Do(Action.stateDivide) {
                Assign(state.quotient, to: state.dividend / state.divisor)
            }
            Do(Action.helperDivide) {
                Assign(state.quotient, to: signedQuotient(state.dividend, by: state.divisor))
            }
            Do(Action.rawLocal) {
                let value: Int = 5 / -2
                Assign(state.quotient, to: value)
            }
            Do(Action.zeroDivide) {
                Assign(state.quotient, to: Expr<Int>(5) / 0)
            }
            Do(Action.overflowDivide) {
                Assign(state.quotient, to: Expr<Int>(Int.min) / -1)
            }
        }
    }
}
