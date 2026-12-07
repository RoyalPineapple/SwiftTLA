import SwiftTLA
import SwiftTLAMacros

struct EvaluatedNumericEnumProjectionFixture {
    enum Step: String, CaseIterable, FiniteTLAValueDomain {
        case advance
        static let defaultValue = Self.advance
        static let finiteValues = allCases
    }

    enum Number: Int, CaseIterable, FiniteTLAValueDomain {
        case one = 1
        case seven = 7
        static let defaultValue = Self.one
        static let finiteValues = allCases
    }

    static var spec: TLASpec {
        #spec {
            let number = Var<Number>("number")
            let sum = Var<Int>("sum")
            Variable(number, Number.one)
            Variable(sum, 0)
            let algorithm = Algorithm(label: "EvaluatedNumericEnumProjection") {
                Do(Step.advance) {
                    Assign(number, to: Number.one)
                    Assign(sum, to: Expr<Int>(number.stateExpr) + 9223372036854775807)
                }
            }
            algorithm
        }
    }
}
