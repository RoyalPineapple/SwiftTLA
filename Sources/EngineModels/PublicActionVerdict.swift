import SwiftTLA
import SwiftTLAMacros

/// Decides whether one public action of a generated machine meets its expected result.
///
/// ## Why this matters
///
/// A Swift developer can specify a state an action can produce, or an expected rejection or evaluation error.
/// This check is different from exploring every possible transition. It constructs one machine in a requested initial state
/// and asks what one public send of the action does there.
///
/// In TLA+ an action is a relation: it can have several next states. An expected state is met when it is one of them.
/// For example, an action that takes `let side = try #oneOf([1, 2])` meets an expectation of either side, and fails one
/// of side 3.
///
/// ## Observations
///
/// `PublicActionExpectation.swift` initializes the machine, collects the outcomes of the send and compares the typed
/// states and errors. Collecting the outcomes never changes the machine.
/// The model receives the outcome kind of the expectation and the observed result, and whether their payloads match: for
/// a state, whether the expected state is one of the successors.
/// An observed kind can be a state, no successor, a model evaluation failure, an unsupported error, or an invalid start.
///
/// `decide` gives `.invalidStart` priority when the machine cannot initialize. Otherwise it compares the expected and
/// observed kinds and payloads. Unsupported errors do not pass an expectation, even if their descriptions match.
///
/// The stateful `inspect` action receives the same observations and records them. It runs the decision once and sets `verdict`.
/// The caller uses the same helper during a real public action check.
///
/// ## What the model checks
///
/// The claims distinguish invalid initialization from a failed action expectation. Every evaluated interaction has a verdict.
/// A passing verdict requires the correct type of result and a matching payload.
/// `terminates` requires the one assessment to complete. The model relies on observations of typed equality from the
/// actual machine adapter.
@Fair
@TLAModel
package struct PublicActionVerdict {
    package enum Kind: String, CaseIterable, Sendable {
        case state, noSuccessor, evaluationFailure, unsupported, invalidStart
    }
    package enum Verdict: String, CaseIterable, Sendable {
        case pending, passed, failed, invalidStart
    }

    private(set) var expectedKind: Kind = .state
    private(set) var observedKind: Kind = .state
    private(set) var payloadMatches: Bool = false
    private(set) var evaluated: Bool = false
    private(set) package var verdict: Verdict = .pending

    package static func decide(expected: Kind, observed: Kind, matches: Bool) -> Verdict {
        let correct = matches && expected == observed && expected != .unsupported
        return observed == .invalidStart ? .invalidStart : (correct ? .passed : .failed)
    }

    @Action mutating func inspect(expected: Kind, observed: Kind, matches: Bool) throws {
        try #when(!evaluated && expected != .invalidStart)
        expectedKind = expected
        observedKind = observed
        payloadMatches = matches
        verdict = Self.decide(expected: expected, observed: observed, matches: matches)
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
    @Invariant var passedRequiresCorrectResult: Bool {
        verdict == .pending || (verdict == .passed) == (payloadMatches && expectedKind == observedKind
            && expectedKind != .unsupported)
    }
    @Temporal var terminates: TemporalProperty { .eventually(verdict != .pending) }
}
