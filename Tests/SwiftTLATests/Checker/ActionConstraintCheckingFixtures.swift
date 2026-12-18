import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// The process counts to 3; the action constraint lets the checker follow only steps that end at 1 or below.
@TLAModel(named: "ActionConstrainedCounter")
struct ActionConstrainedCounter {
    private(set) var count: Int = 0

    @Process("counter", label: "ActionConstrainedCounter")
    private static func run() async throws {
        while true {
            try await advance()
        }
    }

    @Step private mutating func advance() throws {
        try #when(count < 3)
        count += 1
    }

    @TLAName("ActionConstraint") @ActionConstraint func allowed(next: Self) -> Bool { next.count <= 1 }
    @TLAName("BelowTwo") @Invariant var belowTwo: Bool { count < 2 }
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
    package let excludeAction: Bool

    private(set) var value: Int = 0

    @Action mutating func advance() throws {
        try #when(value == 0)
        value = 1
    }

    @Constraint var remainsZero: Bool { value == 0 }
    @ActionConstraint func permitted(next: Self) -> Bool { !excludeAction || next.value == 0 }
    @StateView var byValue: Int { value }
    @TLAName("AtZero") @Invariant var atZero: Bool { value == 0 }
}
