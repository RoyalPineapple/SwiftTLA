import SwiftTLA
import SwiftTLAMacros

/// Swift division of 5 by -2 in a literal, a local, state fields and a helper. Each gives -2.
@TLAModel
struct SignedDivisionOutputModel {
    private(set) var quotient: Int = 0
    private(set) var dividend: Int = 5
    private(set) var divisor: Int = -2

    static func signedQuotient(_ numerator: Int, by denominator: Int) -> Int {
        numerator / denominator
    }

    @Action mutating func divide() { quotient = 5 / -2 }

    @Action mutating func rawLocal() {
        let value: Int = 5 / -2
        quotient = value
    }

    @Action mutating func stateDivide() { quotient = dividend / divisor }

    @Action mutating func helperDivide() { quotient = Self.signedQuotient(dividend, by: divisor) }
}
