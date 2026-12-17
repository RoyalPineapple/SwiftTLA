import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

// Formal-boundary fixture: an invalid action exposes premature enabledness evaluation.
@TLAModel
struct GuardedEnabledness {
    var count: Int = 0

    @Action("divide") mutating func divide() { count = 1 / count }
    @Action("stay") mutating func stay() throws { try require(true) }
    @Action("guardedStay") mutating func guardedStay() throws { try require(count == 0 || isEnabled(.action(.divide))) }
    @Action("blocked") mutating func blocked() throws { try require(count > 0 && isEnabled(.action(.divide))) }

    @Constraint var admissibleCount: Bool { count == 0 || isEnabled(.action(.divide)) }
    @Invariant("guardedInvariant") var guardedInvariant: Bool { count == 0 || isEnabled(.action(.divide)) }
    @Invariant("demandedInvariant") var demandedInvariant: Bool { isEnabled(.action(.divide)) }
    @Reachable("guardedReachable") var guardedReachable: Bool { count == 0 || isEnabled(.action(.divide)) }
    @Reachable("demandedReachable") var demandedReachable: Bool { isEnabled(.action(.divide)) }

    @Temporal("stutter") var stutter: TemporalProperty { .alwaysStep(on: count) { before, after in isEnabled(.action(.divide)) } }
    @Temporal("guarded") var guarded: TemporalProperty { .always(count == 0 || isEnabled(.action(.divide))) }
    @Temporal("alternative") var alternative: TemporalProperty { .always(isEnabled(.action(.stay)) || isEnabled(.action(.divide))) }
    @Temporal("demanded") var demanded: TemporalProperty { .always(isEnabled(.action(.divide))) }
    @Temporal("transitive") var transitive: TemporalProperty { .always(isEnabled(.action(.guardedStay))) }
}

@TLAModel
struct EnablednessFailureHistory {
    var count: Int = 0
    var started: Bool = false

    @Action("divide") mutating func divide() {
        count = 1 / count
    }

    @Action("query") mutating func query() throws {
        started = true
        try require(isEnabled(.action(.divide)))
    }
}

@TLAModel(.fixture)
enum BoundStepEnabledness {
    @_FixtureConfiguration struct Configuration {
        @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([1, 2])])) package let choices: Set<Int>
    }

    @_FixtureState struct State {
        var count: Int = 0
    }

    enum Action: Hashable, Sendable {
        case advance(amount: Int)
        case finish
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "BoundStepEnabledness") { state, config in
            let advance = Do(Action.Label.advance, over: config.choices) { amount in
                Guard(state.count < 2)
                Assign(state.count, to: state.count + amount)
            }
            let finish = Do(Action.Label.finish, when: state.count >= 2) { Skip() }
            WeakFairness(advance)
            StrongFairness(finish)
            Invariant("Enabled") {
                advance.enabled == (!config.choices.isEmpty && state.count < 2)
                    && finish.enabled == (state.count >= 2)
            }
            Temporal("Finished", .eventually(finish.enabled))
            Validation("choicesValidation", label: "Choices") {
                Bind(config.choices, to: Set<Int>([1, 2]))
            }
        }
    }
}
