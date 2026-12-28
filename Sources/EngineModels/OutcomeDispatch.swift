import SwiftTLA
import SwiftTLAMacros

/// Strict dispatch scans distinct successes until the producer finishes or throws.
/// Equal snapshots with equal replies count once. A refusal offers no result.
/// Even after two distinct successes, the next requested alternative can fault.
/// That first fault ends the scan and propagates before any result is selected.
///
/// The producer keeps the first typed snapshot and reply. The check uses
/// `observations` to verify the prefix and its saturated success count.
/// A false entry denotes the faulting alternative and must be last. Only
/// `finish` classifies a completed scan. Its three possible counts are zero,
/// one and at least two. `initialSelection` selects the starting domain.
@Fair
@TLAModel
package struct OutcomeDispatch {
    package enum Verdict: String, CaseIterable, Sendable {
        case missing, one, ambiguous
    }
    package enum Selection: String, CaseIterable, Sendable {
        case enumerate, one, empty
    }
    package enum Phase: String, CaseIterable, Sendable {
        case visiting, failed, done
    }

    let alternatives: Int
    private(set) var observations: [Bool] = []
    private(set) var successes = 0
    /// Only a completed scan publishes a selection.
    private(set) var outcome: Verdict = .missing
    private(set) var phase: Phase = .visiting

    @Assumption var validAlternatives: Bool { alternatives >= 0 }

    static func classify(successes: Int) -> Verdict {
        successes == 0 ? Verdict.missing : (successes == 1 ? Verdict.one : Verdict.ambiguous)
    }

    static func recordSuccess(_ previous: Int) -> Int { previous < 2 ? previous + 1 : 2 }

    static func initialSelection(selected: Bool, matches: Bool) -> Selection {
        !selected ? Selection.enumerate : (matches ? Selection.one : Selection.empty)
    }

    @Action mutating func visit(@In([false, true]) succeeds: Bool) throws {
        try #when(phase == .visiting && observations.count < alternatives)
        observations.append(succeeds)
        if succeeds {
            successes = Self.recordSuccess(successes)
        } else {
            phase = .failed
        }
    }

    @Action mutating func finish() throws {
        try #when(phase == .visiting && observations.count == alternatives)
        phase = .done
        outcome = Self.classify(successes: successes)
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws { try #when(phase != .visiting) }

    @Invariant var saturatedCountIsCorrect: Bool {
        let successful = observations.filter { succeeds in succeeds }.count
        return successes == (successful < 2 ? successful : 2)
    }

    @Invariant var firstFaultEndsTheScan: Bool {
        phase == .failed ? !observations.isEmpty && !observations[observations.count - 1]
            && (0..<observations.count - 1).allSatisfy { earlier in observations[earlier] }
            : observations.allSatisfy { succeeds in succeeds }
    }

    @Invariant var onlyCompleteSuccessesAreClassified: Bool {
        observations.count <= alternatives && (phase == .done ? observations.count == alternatives : outcome == .missing)
    }

    @Invariant var onlyOneSuccessIsSelected: Bool {
        phase != .done || (outcome == Verdict.one) == (observations.count == 1)
    }

    @Invariant var emptyOrAmbiguousAreDistinguished: Bool {
        phase != .done || ((outcome == Verdict.missing) == observations.isEmpty
            && (outcome == Verdict.ambiguous) == (observations.count > 1))
    }

    @Temporal var terminates: TemporalProperty { .eventually(phase != .visiting) }
}
