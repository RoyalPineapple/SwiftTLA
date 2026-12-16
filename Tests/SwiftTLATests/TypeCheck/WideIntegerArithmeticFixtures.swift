import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum WideIntegerArithmeticModel: Sendable {
    @_FixtureState struct State {
        var input: Int = 65_535
        var negative: Int = -4_294_901_760
        var product: Int = 0
        var difference: Int = 0
        var computed: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case compute
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.compute, when: !state.computed) {
                Assign(state.product, to: state.input * state.input)
                Assign(state.difference, to: state.negative - state.input)
                Assign(state.computed, to: true)
            }
            Invariant("ExpectedResult") {
                !state.computed || (state.product == 4_294_836_225 && state.difference == -4_294_967_295)
            }
        }
    }
}

@TLAModel(.fixture)
enum WideIntegerOverflowModel: Sendable {
    @_FixtureState struct State {
        var operand: Int
        var minusOne: Int = -1
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case compute
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                operand: .oneOf(SetExpr<Int>.literal(Int.min, Int.max)))
            Do(Action.compute) {
                Assign(state.result, to: state.operand - state.minusOne)
                Assign(state.result, to: state.operand * state.minusOne)
            }
        }
    }
}

@TLAModel(.fixture)
enum WideProductLimitModel: Sendable {
    @_FixtureState struct State {
        var operand: Int
        var result: Int = 0
        var computed: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case multiply
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                operand: .oneOf(SetExpr<Int>.literal(
                    -1_152_921_504_606_846_977, -1_152_921_504_606_846_976,
                    1_152_921_504_606_846_975, 1_152_921_504_606_846_976)))
            Do(Action.multiply, when: !state.computed) {
                Assign(state.result, to: state.operand * 8)
                Assign(state.computed, to: true)
            }
            Invariant("ProductAtLimit") {
                !state.computed || state.result == If(state.operand < 0, then: Int.min, else: Int.max - 7)
            }
        }
    }
}
