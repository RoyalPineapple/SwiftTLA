import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture, refinementTarget: true)
enum ConfiguredWideIntegerSuccessModel {
    @_FixtureState struct State {
        var small: Int = 0
        var maximum: Int = 0
        var committed: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case add
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ConfiguredWideIntegerSuccess") { state in
            Do(Action.add) {
                Assign(state.small, to: 2_147_483_647)
                Assign(state.small, to: state.small + 1)
                Assign(state.maximum, to: 9_223_372_036_854_775_807)
                Assign(state.maximum, to: state.maximum + 0)
                Assign(state.committed, to: true)
            }
            let add = Expect(sending: .add, from: .init(small: 0, maximum: 0, committed: false),
                toProduce: .init(small: 2_147_483_648, maximum: Int.max, committed: true))
            Validation("wideSend") {}.checking(only: [add])
            Invariant("CommittedValues") {
                !state.committed || (state.small == 2_147_483_648 && state.maximum == 9_223_372_036_854_775_807)
            }
        }
    }
}

@TLAModel(.fixture)
enum ConfiguredWideIntegerRefinementSource {
    @_FixtureState struct State {
        var count: Int = 0
        var flag: Bool = false
        var limit: Int = 9_223_372_036_854_775_807
    }

    enum Action: String, CaseIterable, Sendable {
        case choose
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.choose) {
                If(state.count < state.limit) {
                    Assign(state.count, to: 7)
                    Assign(state.flag, to: true)
                    Assign(state.count, to: state.limit + 1)
                } else: {
                    Assign(state.flag, to: false)
                }
            }

            let projected = Instance(of: ConfiguredWideIntegerSuccessModel.Machine.self) {}
            Refinement("Projected", instance: projected) {
                Map(\.small, from: Expr<Int>(0))
                Map(\.maximum, from: state.limit)
                Map(\.committed, from: state.flag)
            }
        }
    }
}

@TLAModel(.fixture)
enum ConfiguredWideIntegerParameterModel {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(IntRange(1, through: 2)) package let increment: Int
        @TLADomain(Set<Int>([9_223_372_036_854_775_807])) package let ceiling: Int
    }

    @_FixtureState struct State {
        var value: Int = 2_147_483_647
    }

    enum Action: String, CaseIterable, Sendable {
        case add
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "ConfiguredWideIntegerParameter") { state, config in
            Do(Action.add, when: state.value == 2_147_483_647) { state.value += config.increment }
            Invariant("UnderCeiling") { state.value <= config.ceiling }
            Validation("Boundary") {
                Bind(config.increment, to: 2)
                Bind(config.ceiling, to: Int.max)
            }
        }
    }
}

@TLAModel(.fixture, refinementTarget: true)
enum ConditionalArithmeticModel {
    @_FixtureState struct State {
        var start: Int = 1
        var limit: Int = 9_223_372_036_854_775_807
        var armed: Bool = false
        var first: Int = 0
        var second: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case copy
        case arm
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ConditionalArithmetic") { state in
            let end = state.start + 1
            let clipped = If(state.limit < end, then: state.limit, else: end)
            let selected = If(state.armed, then: state.limit + 2, else: clipped)
            Do(Action.copy) {
                state.first.set(selected)
                state.second.set(selected)
            }
            Do(Action.arm) { state.armed.set(true) }
        }
    }
}
