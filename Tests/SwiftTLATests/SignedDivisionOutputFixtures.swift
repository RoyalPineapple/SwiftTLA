import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum SignedDivisionOutputModel: Sendable {
    struct State {
        var quotient: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case divide
        case formalDivide
        case integerDivide
        case formalLocal
        case rawLocal
        case zeroDivide
        case overflowDivide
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
