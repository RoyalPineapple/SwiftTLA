import SwiftTLA
import SwiftTLAMacros

/// The order and verdict of native refinement: every concrete initial snapshot must map to an abstract
/// initial snapshot; every concrete edge must stutter or be an abstract transition. Then and only then
/// can missing traversal evidence or a failure of abstract fairness determine the result.
///
/// Concrete snapshots and projected snapshots are numbered by the runtime. In initial-state discovery
/// order, `initialAllowed` records whether each initial concrete state maps to an abstract starting state.
/// Edges use the concrete graph's source and edge-list order. For a non-stuttering edge, the runtime
/// answers the request in `probing` by evaluating the mapped source's abstract successors; stuttering
/// edges are accepted here without forcing that evaluation. Abstract fairness is tested in declaration
/// order and the existence of a concrete fair behavior is tested only after every condition passed and
/// there is no other scope limitation. The runtime supplies the transition and fairness evidence, and
/// reads the first failure or the final verdict from this model.
@Fair
@TLAModel
package struct RefinementSearch {
    package enum Phase: String, CaseIterable, Sendable {
        case initials, edges, probing, fairness, fairBehavior, done
    }

    package enum Verdict: String, CaseIterable, Sendable {
        case pending, satisfied, initialFailure, transitionFailure, fairnessFailure
        case traversalContext, viewOmitted, fingerprintOmitted, fairnessUnavailable, noFairBehavior
    }

    package enum Scope: String, CaseIterable, Sendable {
        case full, traversal, view, fingerprint
    }

    package let initialAllowed: [Bool]
    package let offsets: [Int]
    package let targets: [Int]
    /// A number for each projected snapshot, equal exactly when the projections are equal.
    package let projections: [Int]
    package let fairnessCount: Int
    package let scope: Scope
    package let fairnessUnavailable: Bool

    private(set) package var phase: Phase = .initials
    private(set) package var verdict: Verdict = .pending
    /// First unconfirmed initial-state occurrence, then first failing occurrence if there is one.
    private(set) package var initial: Int = 0
    /// Source and first unconfirmed edge-list position, then first failing edge if there is one.
    private(set) package var source: Int = 0
    private(set) package var edge: Int = 0
    /// First unconfirmed fairness condition, then first failing condition if there is one.
    private(set) package var condition: Int = 0
    /// Number of accepted observations, including stuttering edges, forming the confirmed prefix.
    private(set) package var approvedEdges: Int = 0
    private(set) package var approvedConditions: Int = 0

    @Assumption var validGraph: Bool {
        let shape = offsets.count == projections.count + 1 && offsets[0] == 0
            && offsets[projections.count] == targets.count
        let ordered = shape && (0..<projections.count).allSatisfy { index in offsets[index] <= offsets[index + 1] }
        return ordered && (0..<targets.count).allSatisfy { index in
            targets[index] >= 0 && targets[index] < projections.count
        } && fairnessCount >= 0
    }

    static func scopeLimit(traversal: Bool, view: Bool, fingerprint: Bool) -> Scope {
        traversal ? .traversal : (view ? .view : (fingerprint ? .fingerprint : .full))
    }

    static func scopeVerdict(_ scope: Scope) -> Verdict {
        scope == .traversal ? .traversalContext
            : (scope == .view ? .viewOmitted : (scope == .fingerprint ? .fingerprintOmitted : .satisfied))
    }

    @Action mutating func scanInitial() throws {
        try #when(phase == .initials)
        if initial == initialAllowed.count {
            phase = .edges
        } else if initialAllowed[initial] {
            initial += 1
        } else {
            verdict = .initialFailure
            phase = .done
        }
    }

    @Action mutating func scanEdge() throws {
        try #when(phase == .edges)
        if source == projections.count {
            if scope == .traversal {
                verdict = .traversalContext
                phase = .done
            } else if fairnessCount == 0 {
                verdict = Self.scopeVerdict(scope)
                phase = .done
            } else if fairnessUnavailable {
                verdict = .fairnessUnavailable
                phase = .done
            } else {
                phase = .fairness
            }
        } else if edge == offsets[source + 1] {
            source += 1
        } else if projections[source] == projections[targets[edge]] {
            approvedEdges += 1
            edge += 1
        } else {
            phase = .probing
        }
    }

    @Action mutating func answerTransition(allowed: Bool) throws {
        try #when(phase == .probing)
        if allowed {
            approvedEdges += 1
            edge += 1
            phase = .edges
        } else {
            verdict = .transitionFailure
            phase = .done
        }
    }

    @Action mutating func answerFairness(holds: Bool) throws {
        try #when(phase == .fairness && condition < fairnessCount)
        if holds {
            approvedConditions += 1
            condition += 1
            if condition == fairnessCount {
                if scope == .full {
                    phase = .fairBehavior
                } else {
                    verdict = Self.scopeVerdict(scope)
                    phase = .done
                }
            }
        } else {
            verdict = .fairnessFailure
            phase = .done
        }
    }

    @Action mutating func answerFairBehavior(exists: Bool) throws {
        try #when(phase == .fairBehavior)
        verdict = exists ? .satisfied : .noFairBehavior
        phase = .done
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws {
        try #when(phase == .done)
    }

    @Invariant var cursorsInRange: Bool {
        initial >= 0 && initial <= initialAllowed.count && source >= 0 && source <= projections.count
            && edge >= 0 && edge <= targets.count && condition >= 0 && condition <= fairnessCount
            && (source == projections.count || (edge >= offsets[source] && edge <= offsets[source + 1]))
    }

    @Invariant var previousInitialsAreAllowed: Bool {
        (0..<initial).allSatisfy { index in initialAllowed[index] }
    }

    @Invariant var initialsPrecedeTransitionChecks: Bool {
        phase == .initials || verdict == .initialFailure || initial == initialAllowed.count
    }

    @Invariant var everyPreviousEdgeWasApproved: Bool {
        approvedEdges == edge
    }

    @Invariant var onlyNonstutteringEdgesRequireProbe: Bool {
        (phase != .probing && verdict != .transitionFailure) || (
            source < projections.count && edge >= offsets[source] && edge < offsets[source + 1]
                && projections[source] != projections[targets[edge]])
    }

    @Invariant var everyPreviousConditionWasApproved: Bool {
        approvedConditions == condition
    }

    @Invariant var fairnessFollowsTransitionChecks: Bool {
        (phase != .fairness && phase != .fairBehavior && verdict != .fairnessFailure
            && verdict != .noFairBehavior) || (edge == targets.count && source == projections.count
                && scope != .traversal && fairnessCount > 0 && !fairnessUnavailable)
    }

    @Invariant var doneHasVerdict: Bool { (phase == .done) == (verdict != .pending) }

    @Invariant var initialFailureIsFirstRejected: Bool {
        verdict != .initialFailure || (initial < initialAllowed.count && !initialAllowed[initial] && edge == 0)
    }

    @Invariant var satisfiedExhaustsEveryCheck: Bool {
        verdict != .satisfied || (initial == initialAllowed.count && edge == targets.count
            && source == projections.count && condition == fairnessCount && scope == .full)
    }

    @Invariant var scopeLimitKeepsFirstOmission: Bool {
        Self.scopeLimit(traversal: true, view: true, fingerprint: true) == .traversal
            && Self.scopeLimit(traversal: true, view: false, fingerprint: false) == .traversal
            && Self.scopeLimit(traversal: false, view: true, fingerprint: true) == .view
            && Self.scopeLimit(traversal: false, view: true, fingerprint: false) == .view
            && Self.scopeLimit(traversal: false, view: false, fingerprint: true) == .fingerprint
            && Self.scopeLimit(traversal: false, view: false, fingerprint: false) == .full
    }

    @Invariant var scopeVerdictFollowsChecks: Bool {
        let scopeResult = verdict == .traversalContext || verdict == .viewOmitted || verdict == .fingerprintOmitted
        return !scopeResult || (verdict == Self.scopeVerdict(scope) && source == projections.count
            && (scope == .traversal || condition == fairnessCount))
    }

    @Invariant var fairnessUnavailableHasPrecedence: Bool {
        verdict != .fairnessUnavailable || (fairnessUnavailable && scope != .traversal
            && fairnessCount > 0 && condition == 0 && source == projections.count)
    }

    @Invariant var fairBehaviorRequiresAllConditions: Bool {
        (phase != .fairBehavior && verdict != .noFairBehavior) || (scope == .full && condition == fairnessCount)
    }

    @Temporal var terminates: TemporalProperty { .eventually(phase == .done) }
}
