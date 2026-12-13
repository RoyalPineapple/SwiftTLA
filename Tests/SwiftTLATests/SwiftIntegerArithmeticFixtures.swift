import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum SwiftOperandFailureOrderModel: Sendable {
    struct State {
        var numerator: Int = 9_223_372_036_854_775_807
        var divisor: Int = 0
        var quotient: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case compute
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.compute) {
                Assign(state.quotient, to: (state.numerator + 1) / (1 / state.divisor))
            }
        }
    }
}

@TLAModel
enum SwiftSignedMatrixModel: Sendable {
    struct State {
        var dividend: Int
        var divisor: Int
        var quotient: Int = 0
        var remainder: Int = 0
        var computed: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case compute
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
            Extends(.naturals)
            let state = State.initially(in: scope,
                dividend: .oneOf(SetExpr<Int>.literal(-7, -1, 7)),
                divisor: .oneOf(SetExpr<Int>.literal(-3, 3)))
            Do(Action.compute, when: !state.computed) {
                Assign(state.quotient, to: state.dividend / state.divisor)
                Assign(state.remainder, to: state.dividend % state.divisor)
                Assign(state.computed, to: true)
            }
            Invariant("ExpectedSignedValues") {
                !state.computed || (
                    state.quotient == If(state.dividend == -1, then: 0,
                        else: If((state.dividend < 0) == (state.divisor < 0), then: 2, else: -2))
                    && state.remainder == If(state.dividend < 0, then: -1, else: 1))
            }
        }
    }
}

@TLAModel
enum SwiftHelperDivisionFailureModel: Sendable {
    struct State {
        var dividend: Int = 7
        var divisor: Int = 0
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case compute
    }

    static func quotient(_ numerator: Int, by denominator: Int) -> Int {
        numerator / denominator
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.compute) {
                Assign(state.result, to: quotient(state.dividend, by: state.divisor))
            }
        }
    }
}

@TLAModel
enum SwiftArithmeticPlacementModel: Sendable {
    struct State {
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
