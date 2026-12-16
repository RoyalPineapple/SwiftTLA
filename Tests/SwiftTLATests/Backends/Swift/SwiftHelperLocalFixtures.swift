import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum SwiftHelperLocalsModel: Sendable {
    @_FixtureState struct State {
        var dividend: Int = 5
        var divisor: Int = 0
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case eager
        case formal
        case skipped
        case success
    }

    static func select(_ dividend: Int, by divisor: Int) -> Int {
        let quotient = dividend / divisor
        return dividend == 5 ? 7 : quotient
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            FormalDefinition("FormalSelect", parameters: [.value("lhs"), .value("rhs")],
                body: StateExpr.letValue("quotient",
                    StateExpr.variable("lhs").integerDivided(by: StateExpr.variable("rhs")),
                    StateExpr.if(StateExpr.variable("lhs") == 5, then: 7, else: StateExpr.variable("quotient"))))
            Do(Action.eager) {
                Assign(state.result, to: select(state.dividend, by: state.divisor))
            }
            Do(Action.formal) {
                Assign(state.result, to: FormalCall(as: Int.self, "FormalSelect", state.dividend, state.divisor))
            }
            Do(Action.skipped) {
                Assign(state.result, to: If(state.divisor == 0, then: 7,
                    else: select(state.dividend, by: state.divisor)))
            }
            Do(Action.success) {
                Assign(state.result, to: select(state.dividend, by: state.divisor + 1))
            }
        }
    }
}
