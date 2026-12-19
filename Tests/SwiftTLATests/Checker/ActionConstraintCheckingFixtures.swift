import SwiftTLA
import SwiftTLAMacros

/// The process counts to 3; the action constraint lets the checker follow only steps that end at 1 or below.
@TLAModel
struct ActionConstrainedCounter {
    private(set) var count: Int = 0

    @TLAName("counter") @Process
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

/// `pick` has two arms: the first sets `result` to 1, the second divides by the zero `divisor` and traps.
@TLAModel
struct ActionConstrainedMixedOutcomeModel {
    private(set) var divisor: Int = 0
    private(set) var result: Int = 0

    @Action mutating func pick() throws {
        if try #oneOf([true, false]) {
            result = 1
        } else {
            result = 1 / divisor
        }
    }

    @ActionConstraint func allowed(next: Self) -> Bool { next.result >= 0 }
}

/// The same two arms as `ActionConstrainedMixedOutcomeModel`, without an action constraint.
@TLAModel
struct MixedOutcomeModel {
    private(set) var divisor: Int = 0
    private(set) var result: Int = 0

    @Action mutating func pick() throws {
        if try #oneOf([true, false]) {
            result = 1
        } else {
            result = 1 / divisor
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
