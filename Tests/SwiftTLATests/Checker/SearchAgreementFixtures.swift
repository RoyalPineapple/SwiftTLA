import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// Four states and four edges; nothing to violate, fail or reach.
@TLAModel
struct SearchAgreementDiamond {
    var left: Int = 0
    var right: Int = 0

    @Action("raiseLeft") mutating func raiseLeft() throws {
        try require(left == 0)
        left = 1
    }

    @Action("raiseRight") mutating func raiseRight() throws {
        try require(right == 0)
        right = 1
    }
}

/// The initial state has a harmless first successor and a violating second successor.
@TLAModel
struct SearchAgreementLimitBeforeViolation {
    var value: Int = 0

    @Action("stepToOne") mutating func stepToOne() throws {
        try require(value == 0)
        value = 1
    }

    @Action("stepToTwo") mutating func stepToTwo() throws {
        try require(value == 0)
        value = 2
    }

    @Invariant("BelowTwo") var belowTwo: Bool { value < 2 }
    @Reachable("FirstSuccessor") var firstSuccessor: Bool { value == 1 }
    @Reachable("Never") var never: Bool { value == 3 }
}

/// A two-state cycle returns to the initial state at behavior length three.
@TLAModel(.fixture)
enum SearchAgreementLevelBoundedCycle {
    @_FixtureState struct State {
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
struct SearchAgreementFailingStep {
    var value: Int = 0
    var quotient: Int = 0

    @Action("divide") mutating func divide() {
        quotient = 2 / value
    }

    @Action("advance") mutating func advance() throws {
        try require(value < 1)
        value += 1
    }
}

/// Two of the three states match the reachability goal.
@TLAModel
struct SearchAgreementRepeatedGoal {
    var value: Int = 0

    @Action("advance") mutating func advance() throws {
        try require(value < 2)
        value += 1
    }

    @Reachable("Positive") var positive: Bool { value > 0 }
}

/// Three complete states that a view on `phase` merges into two.
@TLAModel(.fixture)
enum SearchAgreementViewedCounter {
    @_FixtureState struct State {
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
            Validation("byPhase") { }.viewing(state.phase)
        }
    }
}

/// A view on `phase` merges the third complete state into the first. The state that breaks
/// `historyBelowTwo` is therefore never a new view state; `phaseStaysZero` breaks in the second state.
@TLAModel(.fixture)
enum SearchAgreementViewedInvariants {
    @_FixtureState struct State {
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
