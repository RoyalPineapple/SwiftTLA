import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum IntegerRangeMembershipModel: Sendable {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(IntRange(-3, through: 3)) package let lower: Int
        @TLADomain(IntRange(-3, through: 3)) package let upper: Int
        @TLADomain(IntRange(-4, through: 4)) package let value: Int
    }

    @_FixtureState struct State {
        var result: Bool = false
        var zero: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case check
        case large
        case overflow
        case candidateFailure
        case lowerFailure
        case upperFailure
        case unionFailure
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "IntegerRangeMembershipModel") { state, config in
            Do(Action.check) {
                Assign(state.result, to: IntRange(config.lower, through: config.upper).contains(config.value))
            }
            Do(Action.large) {
                Assign(state.result, to: IntRange(0, through: 9_223_372_036_854_775_807).contains(config.value))
            }
            Do(Action.overflow) {
                Assign(state.result, to: IntRange(0, through: 9_223_372_036_854_775_807).contains(1 / state.zero))
            }
            Do(Action.candidateFailure) {
                Assign(state.result, to: IntRange(1, through: 0).contains(1 / state.zero))
            }
            Do(Action.lowerFailure) {
                Assign(state.result, to: IntRange(1 / state.zero, through: 9_223_372_036_854_775_807).contains(config.value))
            }
            Do(Action.upperFailure) {
                Assign(state.result, to: IntRange(0, through: 1 / state.zero).contains(config.value))
            }
            Do(Action.unionFailure) {
                Assign(state.result, to: IntRange(0, through: 9_223_372_036_854_775_807)
                    .union(SetExpr<Int>.literal(1 / state.zero)).contains(state.zero))
            }
        }
    }
}
