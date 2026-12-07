import SwiftTLA
import SwiftTLAMacros

// Formal-boundary fixture: an invalid action exposes premature enabledness evaluation.
@TLAModel
enum GuardedEnabledness {
    struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case divide
        case stay
        case guardedStay
        case blocked
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GuardedEnabledness") { state in
            let divide = Do(Action.divide) { Assign(state.count, to: 1 / state.count) }
            let stay = Do(Action.stay) { Skip() }
            let guardedStay = Do(Action.guardedStay) {
                Guard(state.count == 0 || divide.enabled)
            }
            let blocked = Do(Action.blocked) {
                Guard(state.count > 0 && divide.enabled)
            }
            divide
            stay
            guardedStay
            blocked
            Constraint(state.count == 0 || divide.enabled)
            Invariant("guardedInvariant") { state.count == 0 || divide.enabled }
            Invariant("demandedInvariant") { divide.enabled }
            Reachable("guardedReachable") { state.count == 0 || divide.enabled }
            Reachable("demandedReachable") { divide.enabled }
            Temporal("stutter", .alwaysStep(on: state.count) { before, after in divide.enabled })
            Temporal("guarded", .always(state.count == 0 || divide.enabled))
            Temporal("alternative", .always(stay.enabled || divide.enabled))
            Temporal("demanded", .always(divide.enabled))
            Temporal("transitive", .always(guardedStay.enabled))
        }
    }
}

@TLAModel
enum BoundStepEnabledness {
    struct Configuration {
        @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([1, 2])])) package let choices: Set<Int>
    }

    struct State {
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
            SwiftTLA.Validation("choicesValidation", label: "Choices") {
                Bind(config.choices, to: Set<Int>([1, 2]))
            }
        }
    }
}
