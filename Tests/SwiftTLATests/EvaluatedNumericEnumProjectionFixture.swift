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
            let algorithm = Algorithm(label: "EvaluatedNumericEnumProjection", scoped: { scope in
                let number = scope.sharedVar(initial: Number.one)
                let sum = scope.sharedVar(initial: 0)
                Do(Step.advance) {
                    Assign(number, to: Number.one)
                    Assign(sum, to: Expr<Int>(number.stateExpr) + 9223372036854775807)
                }
            })
            algorithm
        }
    }
}
