import SwiftTLA
import SwiftTLAMacros

/// Four states and four edges; nothing to violate, fail or reach.
@TLAModel
enum SearchAgreementDiamond {
    struct State {
        var left: Int = 0
        var right: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case raiseLeft
        case raiseRight
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SearchAgreementDiamond") { state in
            Do(Action.raiseLeft, when: state.left == 0) { Assign(state.left, to: 1) }
            Do(Action.raiseRight, when: state.right == 0) { Assign(state.right, to: 1) }
        }
    }
}

/// The initial state has a harmless first successor and a violating second successor.
@TLAModel
enum SearchAgreementLimitBeforeViolation {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case stepToOne
        case stepToTwo
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SearchAgreementLimitBeforeViolation") { state in
            Do(Action.stepToOne, when: state.value == 0) { Assign(state.value, to: 1) }
            Do(Action.stepToTwo, when: state.value == 0) { Assign(state.value, to: 2) }
            Invariant("BelowTwo") { state.value < 2 }
            Reachable("FirstSuccessor") { state.value == 1 }
            Reachable("Never") { state.value == 3 }
        }
    }
}

/// A two-state cycle returns to the initial state at behavior length three.
@TLAModel
enum SearchAgreementLevelBoundedCycle {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case flip
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SearchAgreementLevelBoundedCycle") { state, checkingScope in
            Do(Action.flip) { Assign(state.value, to: 1 - state.value) }
            Invariant("BeforeThirdLevel") { checkingScope.checkingLevel < 3 }
        }
    }
}

/// The first action divides by zero in the initial state; the second action still leads on.
@TLAModel
enum SearchAgreementFailingStep {
    struct State {
        var value: Int = 0
        var quotient: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case divide
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SearchAgreementFailingStep") { state in
            Do(Action.divide) { Assign(state.quotient, to: 2 / state.value) }
            Do(Action.advance, when: state.value < 1) { Assign(state.value, to: state.value + 1) }
        }
    }
}

/// Two of the three states match the reachability goal.
@TLAModel
enum SearchAgreementRepeatedGoal {
    struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SearchAgreementRepeatedGoal") { state in
            Do(Action.advance, when: state.value < 2) { Assign(state.value, to: state.value + 1) }
            Reachable("Positive") { state.value > 0 }
        }
    }
}

/// Three complete states that a view on `phase` merges into two.
@TLAModel
enum SearchAgreementViewedCounter {
    struct State {
        var phase: Int = 0
        var history: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SearchAgreementViewedCounter") { state in
            Do(Action.advance, when: state.history < 2) {
                Assign(state.phase, to: 1 - state.phase)
                Assign(state.history, to: state.history + 1)
            }
            let byPhase = Validation { }.viewing(state.phase)
            byPhase
        }
    }
}

/// A view on `phase` merges the third complete state into the first. The state that breaks
/// `historyBelowTwo` is therefore never a new view state; `phaseStaysZero` breaks in the second state.
@TLAModel
enum SearchAgreementViewedInvariants {
    struct State {
        var phase: Int = 0
        var history: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SearchAgreementViewedInvariants") { state in
            Do(Action.advance, when: state.history < 2) {
                Assign(state.phase, to: 1 - state.phase)
                Assign(state.history, to: state.history + 1)
            }
            let historyBelowTwo = Invariant { state.history < 2 }
            let phaseStaysZero = Invariant { state.phase == 0 }
            Validation("merged") { }.viewing(state.phase).checking(only: [historyBelowTwo]).checkingDeadlock(false)
            Validation("separate") { }.viewing(state.phase).checking(only: [phaseStaysZero]).checkingDeadlock(false)
        }
    }
}
