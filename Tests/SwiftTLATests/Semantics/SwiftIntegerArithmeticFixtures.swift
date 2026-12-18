import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SwiftOperandFailureOrderModel: Sendable {
    private(set) var numerator: Int = 9_223_372_036_854_775_807
    private(set) var divisor: Int = 0
    private(set) var quotient: Int = 0

    @Action("compute")
    mutating func compute() { quotient = (numerator + 1) / (1 / divisor) }
}

@TLAModel
struct SwiftSignedMatrixModel: Sendable {
    private(set) var dividend: Int = anyOf(Set([-7, -1, 7]))
    private(set) var divisor: Int = anyOf(Set([-3, 3]))
    private(set) var quotient: Int = 0
    private(set) var remainder: Int = 0
    private(set) var computed: Bool = false

    @Action("compute")
    mutating func compute() throws {
        try require(!computed)
        quotient = dividend / divisor
        remainder = dividend % divisor
        computed = true
    }

    @Invariant("ExpectedSignedValues")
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

    @Action("compute")
    mutating func compute() { result = Self.quotient(dividend, by: divisor) }
}

@TLAModel(.fixture)
enum SwiftArithmeticPlacementModel: Sendable {
    @_FixtureState struct State {
        var dividend: Int = -7
        var divisor: Int = 3
        var result: Int = 0
        var computed: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case choose
    }

    static func remainder(_ dividend: Int, by divisor: Int) -> Int {
        dividend % divisor
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            let rawRemainder: Int = (-7) % 3
            let typedRemainder: Expr<Int> = (-7) % 3
            let rawQuotient: Int = (-7) / 3
            let typedQuotient: Expr<Int> = (-7) / 3
            let formalQuotient = state.dividend.integerDivided(by: state.divisor)
            let formalModulo = state.dividend.modulo(state.divisor)
            Do(Action.choose, when: !state.computed) {
                With(SetExpr<Int>.literal(
                    10 * rawRemainder + 1, 10 * typedRemainder + 2,
                    10 * rawQuotient + 3, 10 * typedQuotient + 4,
                    10 * (state.dividend / state.divisor) + 5, 10 * remainder(state.dividend, by: state.divisor) + 6,
                    10 * formalQuotient + 7, 10 * formalModulo + 8, 10 * ((state.dividend + 2) / -1) + 9)) { value in
                    Assign(state.result, to: value)
                    Assign(state.computed, to: true)
                }
            }
            Invariant("ExpectedResult") {
                !state.computed || SetExpr<Int>.literal(-9, -8, -17, -16, -15, -4, -23, 28, 59).contains(state.result)
            }
        }
    }
}
