import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum SelectedChecksModel {
    struct State {
        var value: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SelectedChecks") { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                value: .oneOf(SetExpr<Int>.literal(0, 1)))

            let Advance = Algorithm {
                Do(Action.advance, when: state.value == 0) {
                    Assign(state.value, to: 1)
                    Goto(Action.advance)
                }
            }
            Advance
            let safe = Invariant("Safe") { state.value >= 0 }
            let initiallyZero = Invariant("InitiallyZero") { state.value == 0 }
            let reached = Reachable("Reached") { state.value == 1 }
            let staysZero = Always("StaysZero", state.value == 0)
            safe
            initiallyZero
            reached
            staysZero
            let All = Validation {}
                .expect(initiallyZero, .violated).expect(staysZero, .violated).expectDeadlock(.violated)
            All
            let advancesFromZero = Expect(sending: .advance, from: .init(value: 0), toProduce: .init(value: 1))
            let rejectsAfterAdvance = Expect(sending: .advance, from: .init(value: 1), toFailWith: .noMatchingSuccessor)
            let Selected = Validation {}.checking(only: [safe, advancesFromZero, reached, rejectsAfterAdvance]).checkingDeadlock(false)
            Selected
            let graphOnly = Validation(label: "Graph only") {}.checking(only: []).checkingDeadlock(false)
            graphOnly
        }
    }
}

@TLAModel
enum UnselectedPredicateModel {
    struct State {
        var divisor: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case wait
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "UnselectedPredicate") { state in
            let Blocked = Algorithm {
                Do(Action.wait, when: state.divisor < 0) { Goto(Action.wait) }
            }
            Blocked
            let invariant = Invariant("UndefinedInvariant") { 1 / state.divisor == 0 }
            let goal = Reachable("UndefinedGoal") { 1 / state.divisor == 0 }
            let temporal = Always("UndefinedTemporal", 1 / state.divisor == 0)
            invariant
            goal
            temporal
            let graphOnly = Validation(label: "Graph only") {}.checking(only: []).checkingDeadlock(false)
            graphOnly
        }
    }
}
