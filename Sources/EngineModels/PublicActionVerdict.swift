import SwiftTLA
import SwiftTLAMacros

/// Decides whether one public action of a generated machine meets its expected result.
///
/// ## Why this matters
///
/// A Swift developer can specify an expected destination state for an action or an expected rejection or evaluation error.
/// This check is different from exploring every possible transition. It constructs one machine in a requested initial state and sends one action through public dispatch.
///
/// For example, the developer expects an action to fail because it has no successor. The action must report that rejection and preserve the original snapshot.
/// If the action instead succeeds, fails in a different way, or changes the snapshot before reporting failure, the expectation fails.
///
/// ## Observations
///
/// `PublicActionExpectation.swift` initializes the machine, sends the input and compares the typed states and errors.
/// The model receives the outcome kind of the expectation and the observed result. It also receives whether their payloads match and whether the complete snapshot remains equal.
/// An observed kind can be a state, no successor, several successors, a model evaluation failure, an unsupported error, or an invalid start.
///
/// `decide` gives `.invalidStart` priority when the machine cannot initialize. Otherwise it compares the expected and observed kinds and payloads.
/// A matching successful state meets its expectation. A matching supported rejection or evaluation failure also needs an unchanged snapshot.
/// Unsupported errors do not pass an expectation, even if their descriptions match.
///
/// The stateful `inspect` action receives the same observations and records them. It runs the decision once and sets `verdict`.
/// The caller uses the same helper during a real public action check.
///
/// ## What the model checks
///
/// The claims distinguish invalid initialization from a failed action expectation. Every evaluated interaction has a verdict.
/// A passing verdict requires the correct type of result and matching payload, along with rollback for an expected supported failure.
/// `terminates` requires the one assessment to complete. The model relies on observations of typed equality and snapshot preservation from the actual machine adapter.
@Fair
@TLAModel
package struct PublicActionVerdict {
    package enum Kind: String, CaseIterable, Sendable {
        case state, noSuccessor, ambiguous, evaluationFailure, unsupported, invalidStart
    }
    package enum Verdict: String, CaseIterable, Sendable {
        case pending, passed, failed, invalidStart
    }

    private(set) var expectedKind: Kind = .state
    private(set) var observedKind: Kind = .state
    private(set) var payloadMatches: Bool = false
    private(set) var snapshotUnchanged: Bool = false
    private(set) var evaluated: Bool = false
    private(set) package var verdict: Verdict = .pending

    package static func decide(expected: Kind, observed: Kind, matches: Bool, unchanged: Bool) -> Verdict {
        let failureCanMatch = expected == .noSuccessor || expected == .ambiguous || expected == .evaluationFailure
        let correct = matches && expected == observed && (expected == .state || (failureCanMatch && unchanged))
        return observed == .invalidStart ? .invalidStart : (correct ? .passed : .failed)
    }

    @Action mutating func inspect(expected: Kind, observed: Kind, matches: Bool, unchanged: Bool) throws {
        try #when(!evaluated && expected != .invalidStart)
        expectedKind = expected
        observedKind = observed
        payloadMatches = matches
        snapshotUnchanged = unchanged
        verdict = Self.decide(expected: expected, observed: observed, matches: matches, unchanged: unchanged)
        evaluated = true
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws {
        try #when(verdict != .pending)
    }

    @Invariant var evaluatedInteractionHasAVerdict: Bool {
        evaluated == (verdict != .pending)
    }
    @Invariant var invalidStartIsSeparate: Bool {
        (verdict == .invalidStart) == (observedKind == .invalidStart)
    }
    @Invariant var passedRequiresCorrectResultAndRollback: Bool {
        let permitsRejection = expectedKind == .noSuccessor || expectedKind == .ambiguous
            || expectedKind == .evaluationFailure
        return verdict == .pending || (verdict == .passed) == (payloadMatches && expectedKind == observedKind
            && (expectedKind == .state || (snapshotUnchanged && permitsRejection)))
    }
    @Temporal var terminates: TemporalProperty { .eventually(verdict != .pending) }
}
