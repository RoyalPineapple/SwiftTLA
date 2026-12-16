import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum GeneratedArithmeticFailureOrderModel: Sendable {
    @_FixtureState struct State {
        var numerator: Int = 9_223_372_036_854_775_807
        var divisor: Int = 0
        var quotient: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case compute
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedArithmeticFailureOrderModel") { state in
            Do(Action.compute) {
                Assign(state.quotient, to: (state.numerator + 1).integerDivided(by: 1.integerDivided(by: state.divisor)))
            }
        }
    }
}

@TLAModel(.fixture)
enum GeneratedNegativeModuloFailureModel: Sendable {
    @_FixtureState struct State {
        var dividend: Int = -7
        var divisor: Int = -1
        var remainder: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case compute
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedNegativeModuloFailureModel") { state in
            Do(Action.compute) {
                Assign(state.remainder, to: state.dividend.modulo(state.divisor))
            }
        }
    }
}

@TLAModel(.fixture)
enum GeneratedMembershipFailureOrderModel: Sendable {
    @_FixtureState struct State {
        var numerator: Int = 9_223_372_036_854_775_807
        var divisor: Int = 0
        var found: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case compute
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedMembershipFailureOrderModel") { state in
            Do(Action.compute) {
                Assign(state.found, to: SetExpr<Int>.literal(1.integerDivided(by: state.divisor)).contains(state.numerator + 1))
            }
        }
    }
}

@TLAModel(.fixture)
enum GeneratedTupleFailureOrderModel: Sendable {
    @_FixtureState struct State {
        var numerator: Int = 9_223_372_036_854_775_807
        var divisor: Int = 0
        var result: [Int] = []
    }

    enum Action: String, CaseIterable, Sendable {
        case compute
        case overflow
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedTupleFailureOrderModel") { state in
            Do(Action.compute) {
                Assign(state.result, to: TupleExpr<Int>.literal(1.integerDivided(by: state.divisor), state.numerator + 1).assuming(Array<Int>.self))
            }
            Do(Action.overflow) {
                Assign(state.result, to: TupleExpr<Int>.literal(state.numerator + 1, 0).assuming(Array<Int>.self))
            }
        }
    }
}

@TLAModel(.fixture)
enum GeneratedConditionalArithmeticFailureModel: Sendable {
    @_FixtureState struct State {
        var attempt: Bool
        var divisor: Int
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case compute
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedConditionalArithmeticFailureModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                attempt: .oneOf(SetExpr<Bool>.literal(false, true)),
                divisor: .oneOf(SetExpr<Int>.literal(-1, 0)))

            Do(Action.compute) {
                If(state.attempt) {
                    Assign(state.result, to: 1.integerDivided(by: state.divisor))
                } else: {
                    Assign(state.result, to: 1.integerDivided(by: state.divisor + 1))
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum GeneratedFallibleConditionModel: Sendable {
    @_FixtureState struct State {
        var divisor: Int
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case compute
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedFallibleConditionModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                divisor: .oneOf(SetExpr<Int>.literal(9_223_372_036_854_775_807, -3, -2, 0)))

            Do(Action.compute) {
                If(state.divisor + 1 > 0) {
                    Assign(state.result, to: 1.integerDivided(by: state.divisor))
                } else: {
                    Assign(state.result, to: 1.integerDivided(by: state.divisor + 2))
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum GeneratedMembershipConditionalFailureModel: Sendable {
    @_FixtureState struct State {
        var member: Int
        var divisor: Int = 0
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case compute
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedMembershipConditionalFailureModel") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                member: .oneOf(SetExpr<Int>.literal(1, 2)))

            Do(Action.compute) {
                If(SetExpr<Int>.literal(1).contains(state.member)) {
                    Assign(state.result, to: 1.integerDivided(by: state.divisor))
                } else: {
                    Assign(state.result, to: 1)
                }
            }
        }
    }
}
