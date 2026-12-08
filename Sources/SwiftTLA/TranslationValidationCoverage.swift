/// Records which compiled actions one in-compiler translation check compared, and which it
/// left unchecked because their shape lies outside the rules the check implements.
/// A skipped action is recorded with its reason instead of passing silently.
package struct TranslationValidationCoverage: Sendable, Equatable {
    package enum Outcome: Sendable, Equatable {
        /// The check compared both representations of the action and found them equal.
        case validated
        /// The check did not compare the action; the reason names the rule it fell outside.
        case unchecked(reason: String)
    }

    package private(set) var outcomes: [ActionID: Outcome] = [:]

    package init() {}

    package mutating func record(_ action: ActionID, _ outcome: Outcome) {
        outcomes[action] = outcome
    }

    package var validatedCount: Int {
        outcomes.values.filter { $0 == .validated }.count
    }

    package var uncheckedActions: [ActionID] {
        outcomes.filter { $0.value != .validated }.map { $0.key }.sorted { $0.ordinal < $1.ordinal }
    }

    /// For example "validated 2 of 3 actions".
    package var summary: String {
        "validated \(validatedCount) of \(outcomes.count) actions"
    }
}
