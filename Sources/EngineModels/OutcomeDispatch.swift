import SwiftTLA
import SwiftTLAMacros

/// Decides whether a collection of outcomes from an authored action gives a unique successful result.
///
/// ## Why this matters
///
/// An authored action can have several alternatives due to `#oneOf` and other sources of nondeterminism.
/// Public dispatch needs one distinct successor to commit the result. A later alternative can also expose an evaluation failure.
/// For example, one successful alternative and a second failing alternative give a failed action, even though the first result exists.
///
/// The runtime producer has the actual typed outcome values and errors. It uses the generated helpers in `NativeMachineOperations.swift` to decide what those outcomes establish.
/// This model has no access to the payloads. It records the count and order of the observed alternatives.
///
/// ## Configuration and steps
///
/// `alternatives` is the number of outcomes to inspect in a finite model check. `visited` counts the outcomes considered so far.
/// `successes` is a saturated count. It is zero, one, or two, where two means that at least two successes exist.
/// `failures` counts the failed alternatives. `firstFailure` is the one-based position of the first failure, or zero when every observed alternative succeeded.
/// `observations` records the sequence of success and failure answers for the independent claims.
///
/// `visit(succeeds:)` records the next observation. A failure updates the failure count and preserves the first failing position.
/// `recordSuccess` increments the count until it reaches two. The exact successful result remains with the producer.
/// `finish` requires that every alternative has been visited, then calls `classify` for the final verdict.
/// With any failure, the outcome is `.failed`. With no failures, the outcome is `.missing`, `.one` or `.ambiguous`, according to the number of successes.
///
/// The producer also calls `firstFailureIndex` to select the first element in its retained error list. This list contains failures only, so its first one-based index is one.
/// `initialSelection` decides whether to enumerate all starting states or return one selected initial state, if that state matches the selection.
///
/// ## What the model checks
///
/// The invariants check that the saturated success count and the failure count agree with the observations.
/// They require the first failing position to identify the first observed failure. The run must visit all alternatives before it finishes.
/// The outcome claims give failures priority and distinguish no success, exactly one success and several successes.
/// `terminates` requires the finite scan of alternatives to complete under `@Fair`.
@Fair
@TLAModel
package struct OutcomeDispatch {
    package enum Verdict: String, CaseIterable, Sendable {
        case missing, one, ambiguous, failed
    }
    package enum Selection: String, CaseIterable, Sendable {
        case enumerate, one, empty
    }
    package enum Phase: String, CaseIterable, Sendable {
        case visiting, done
    }

    let alternatives: Int
    private(set) var visited = 0
    private(set) var observations: [Bool] = []
    private(set) var successes = 0
    private(set) var failures = 0
    private(set) var firstFailure = 0
    private(set) var outcome: Verdict = .missing
    private(set) var phase: Phase = .visiting

    @Assumption var validAlternatives: Bool { alternatives >= 0 }

    static func classify(successes: Int, failures: Int) -> Verdict {
        failures > 0 ? Verdict.failed : (successes == 0 ? Verdict.missing : (successes == 1 ? Verdict.one : Verdict.ambiguous))
    }

    static func recordSuccess(_ previous: Int) -> Int { previous < 2 ? previous + 1 : 2 }

    static func firstFailureIndex(count: Int) -> Int { count > 0 ? 1 : 0 }

    static func initialSelection(selected: Bool, matches: Bool) -> Selection {
        !selected ? Selection.enumerate : (matches ? Selection.one : Selection.empty)
    }

    @Action mutating func visit(@In([false, true]) succeeds: Bool) throws {
        try #when(phase == .visiting && visited < alternatives)
        visited += 1
        observations.append(succeeds)
        if succeeds {
            successes = Self.recordSuccess(successes)
        } else {
            failures += 1
            firstFailure = firstFailure == 0 ? visited : firstFailure
        }
    }

    @Action mutating func finish() throws {
        try #when(phase == .visiting && visited == alternatives)
        phase = .done
        outcome = Self.classify(successes: successes, failures: failures)
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws { try #when(phase == .done) }

    @Invariant var saturatedCountIsCorrect: Bool {
        let successful = observations.filter { succeeds in succeeds }.count
        return observations.count == visited && successes == (successful < 2 ? successful : 2)
            && failures == observations.filter { succeeds in !succeeds }.count
    }
    @Invariant var firstFailureWasVisited: Bool {
        firstFailure == 0 ? observations.allSatisfy { succeeds in succeeds }
            : firstFailure > 0 && firstFailure <= observations.count && !observations[firstFailure - 1]
                && (0..<firstFailure - 1).allSatisfy { earlier in observations[earlier] }
    }
    @Invariant var visitsEveryAlternativeBeforeFinishing: Bool {
        visited >= 0 && visited <= alternatives && (phase != .done || visited == alternatives)
    }
    @Invariant var failuresPrecedeAllSuccesses: Bool {
        phase != .done || (outcome == Verdict.failed) == (failures > 0)
    }
    @Invariant var onlyOneSuccessIsSelected: Bool {
        phase != .done || (outcome == Verdict.one) == (failures == 0 && visited == 1)
    }
    @Invariant var emptyOrAmbiguousAreDistinguished: Bool {
        phase != .done || ((outcome == Verdict.missing) == (failures == 0 && visited == 0)
            && (outcome == Verdict.ambiguous) == (failures == 0 && visited > 1))
    }
    @Temporal var terminates: TemporalProperty { .eventually(phase == .done) }
}
