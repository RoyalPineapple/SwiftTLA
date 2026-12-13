import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum ActionConstrainedCounter {
    struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ActionConstrainedCounter") { state in
            let counter = Algorithm(label: "ActionConstrainedCounter") {
                While(Action.advance, true) {
                    Guard(state.count < 3)
                    Assign(state.count, to: state.count + 1)
                }
                ActionConstraint(on: state.count) { before, after in after <= 1 }
                Invariant("BelowTwo") { state.count < 2 }
            }
            counter
        }
    }
}

@TLAModel
enum ActionConstrainedRegisterCounter {
    struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ActionConstrainedRegisterCounter") { state, checkingScope in
            let inspections = checkingScope.checkingRegister(as: Int.self, initial: 0)
            let counter = Algorithm(label: "ActionConstrainedRegisterCounter") {
                While(Action.advance, true) {
                    Guard(state.count < 3)
                    Assign(state.count, to: state.count + 1)
                }
                ActionConstraint(on: state.count) { before, after in
                    (before < after) && inspections.set(inspections + 1) && after <= 1
                }
            }
            counter
        }
    }
}

@TLAModel
enum ActionConstrainedMixedOutcomeModel {
    struct State {
        var divisor: Int = 0
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case pick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ActionConstrainedMixedOutcomeModel") { state in
            Do(Action.pick) {
                Either {
                    Assign(state.result, to: 1)
                } or: {
                    Assign(state.result, to: 1 / state.divisor)
                }
            }
            ActionConstraint(on: state.result) { _, after in after >= 0 }
        }
    }
}

@TLAModel
enum FirstStepBoundary {
    struct Configuration {
        @TLADomain(Set<Bool>([false, true])) package let excludeAction: Bool
    }

    struct State { var value: Int = 0 }
    enum Action: String, CaseIterable, Sendable { case advance }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
            Do(Action.advance, when: state.value == 0) { state.value.set(1) }
            Constraint(state.value == 0)
            ActionConstraint(on: state.value) { _, after in !config.excludeAction || after == 0 }
            StateView("byValue", state.value)
            Invariant("AtZero") { state.value == 0 }
        }
    }
}
