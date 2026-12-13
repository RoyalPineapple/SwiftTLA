import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum ViewedHistoryReport {
    struct State {
        var phase: Int = 0
        var history: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.advance, when: state.history < 2) {
                Assign(state.phase, to: 1 - state.phase)
                Assign(state.history, to: state.history + 1)
            }
            ActionConstraint(on: state.history) { _, after in after <= 2 }
            let historyBelowTwo = Invariant { state.history < 2 }
            let historyAtZero = Invariant { state.history == 0 }
            Reachable("historyAtOne") { state.history == 1 }
            Reachable("historyAtTwo") { state.history == 2 }
            StateView("phaseKey", state.phase)
            Validation("byPhase") { }.viewing(state.phase).checking(only: [historyBelowTwo]).checkingDeadlock(false)
            Validation("viewedViolation") { }.viewing(state.phase).checking(only: [historyAtZero]).checkingDeadlock(false)
        }
    }
}

@TLAModel
enum ConstraintReport {
    struct State { var value: Int }
    enum Action: String, CaseIterable, Sendable { case stateExcluded, actionExcluded }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
            let state = State.initially(in: scope, value: .oneOf(IntRange(0, through: 1)))
            Do(Action.stateExcluded, when: state.value == 0) { Assign(state.value, to: 2) }
            Do(Action.actionExcluded, when: state.value == 0) { Assign(state.value, to: 3) }
            Constraint(state.value == 0)
            ActionConstraint(on: state.value) { _, after in after != 3 }
        }
    }
}

@TLAModel
enum BrokenMidnightReport {
    struct State {
        var hour: Int = 23
        var minute: Int = 59
        var second: Int = 59
    }

    enum Action: String, CaseIterable, Sendable {
        case tick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.tick, when: state.minute == 59 && state.second == 59) {
                Assign(state.hour, to: 23)
                Assign(state.minute, to: 0)
                Assign(state.second, to: 0)
            }
            let validTime = Invariant {
                (0...23).contains(state.hour)
                (0...59).contains(state.minute)
                (0...59).contains(state.second)
            }
            let midnightRollover = Expect(sending: .tick,
                from: .init(hour: 23, minute: 59, second: 59), toProduce: .init(hour: 0, minute: 0, second: 0))
            Validation("midnight") { }.checking(only: [validTime, midnightRollover]).checkingDeadlock(false)
        }
    }
}
