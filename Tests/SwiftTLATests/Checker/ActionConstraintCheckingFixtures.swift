import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum ActionConstrainedCounter {
    @_FixtureState struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ActionConstrainedCounter") { state in
            Algorithm("counter", label: "ActionConstrainedCounter") {
                While(Action.advance, true) {
                    Guard(state.count < 3)
                    Assign(state.count, to: state.count + 1)
                }
                ActionConstraint(on: state.count) { before, after in after <= 1 }
                Invariant("BelowTwo") { state.count < 2 }
            }
        }
    }
}

@TLAModel(.fixture)
enum ActionConstrainedRegisterCounter {
    @_FixtureState struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ActionConstrainedRegisterCounter") { state, checkingScope in
            let inspections = checkingScope.checkingRegister(as: Int.self, initial: 0)
            Algorithm("counter", label: "ActionConstrainedRegisterCounter") {
                While(Action.advance, true) {
                    Guard(state.count < 3)
                    Assign(state.count, to: state.count + 1)
                }
                ActionConstraint(on: state.count) { before, after in
                    (before < after) && inspections.set(inspections + 1) && after <= 1
                }
            }
        }
    }
}

@TLAModel(.fixture)
enum ActionConstrainedMixedOutcomeModel {
    @_FixtureState struct State {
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
struct FirstStepBoundary {
    @TLADomain(Set<Bool>([false, true])) package let excludeAction: Bool

    private(set) var value: Int = 0

    @Action("advance") mutating func advance() throws {
        try require(value == 0)
        value = 1
    }

    @Constraint var remainsZero: Bool { value == 0 }
    @ActionConstraint(on: \Self.value)
    func permitted(_ before: Int, _ after: Int) -> Bool { !excludeAction || after == 0 }
    @StateView("byValue") var byValue: Int { value }
    @Invariant("AtZero") var atZero: Bool { value == 0 }
}
