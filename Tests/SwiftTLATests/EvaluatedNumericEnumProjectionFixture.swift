import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum EvaluatedNumericEnumProjectionFixture {
    struct State {
        var number: Number = Number.one
        var sum: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance, Terminating
    }

    enum Number: Int, CaseIterable, FiniteTLAValueDomain {
        case one = 1
        case seven = 7
        static let defaultValue = Self.one
        static let finiteValues = allCases
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "EvaluatedNumericEnumProjectionFixture") { state in
            let algorithm = Algorithm(label: "EvaluatedNumericEnumProjection") {
                Do(Action.advance) {
                    Assign(state.number, to: Number.one)
                    Assign(state.sum, to: Expr<Int>(state.number.stateExpr) + 9223372036854775807)
                }
            }
            algorithm
        }
    }
}
