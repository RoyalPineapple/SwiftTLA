import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SwiftOperandFailureOrderModel: Sendable {
    private(set) var numerator: Int = 9_223_372_036_854_775_807
    private(set) var divisor: Int = 0
    private(set) var quotient: Int = 0

    @Action
    mutating func compute() { quotient = (numerator + 1) / (1 / divisor) }
}

@TLAModel
struct SwiftSignedMatrixModel: Sendable {
    private(set) var dividend: Int = anyOf(Set([-7, -1, 7]))
    private(set) var divisor: Int = anyOf(Set([-3, 3]))
    private(set) var quotient: Int = 0
    private(set) var remainder: Int = 0
    private(set) var computed: Bool = false

    @Action
    mutating func compute() throws {
        try require(!computed)
        quotient = dividend / divisor
        remainder = dividend % divisor
        computed = true
    }

    @TLAName("ExpectedSignedValues") @Invariant
    var expectedSignedValues: Bool {
        !computed || (quotient == (dividend == -1 ? 0 : (dividend < 0) == (divisor < 0) ? 2 : -2)
            && remainder == (dividend < 0 ? -1 : 1))
    }
}

@TLAModel
struct SwiftHelperDivisionFailureModel: Sendable {
    private(set) var dividend: Int = 7
    private(set) var divisor: Int = 0
    private(set) var result: Int = 0

    static func quotient(_ numerator: Int, by denominator: Int) -> Int {
        numerator / denominator
    }

    @Action
    mutating func compute() { result = Self.quotient(dividend, by: divisor) }
}
