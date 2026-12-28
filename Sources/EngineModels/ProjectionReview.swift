import SwiftTLA
import SwiftTLAMacros

/// Checks whether the behavior of one machine follows the rules of another, more abstract machine.
///
/// ## Why this matters
///
/// Refinement lets a developer relate a detailed concrete model to a simpler abstraction of that model.
/// For example, a concrete queue model can expose several internal control states while an abstract queue exposes only its stored values.
/// The developer supplies a mapping from each concrete snapshot to an abstract snapshot.
///
/// Three obligations determine the result. Every concrete initial snapshot must map to an abstract initial snapshot.
/// Each concrete transition must either leave the abstract snapshot unchanged or correspond to an allowed abstract transition.
/// Finally, the concrete behaviors must meet the specified abstract fairness conditions.
/// A transition that leaves the abstract state unchanged is a stuttering transition. It does not need an abstract successor action.
///
/// ## Configuration and indexes
///
/// `ReachabilityGraph.swift` owns the snapshots, the concrete graph, the mapping and abstract successor evaluation. It numbers the observations for this model.
/// `initialAllowed` records whether each concrete initial snapshot maps to an abstract initial snapshot, in discovery order.
/// `projections` holds one abstract identity per concrete state. Equal identities represent equal abstract snapshots.
/// The settled graph has one-based targets. Source and edge cursors are zero-based. The edges of source `s` occupy `offsets[s]..<offsets[s + 1]` in `targets`.
/// `fairnessCount` is the number of ordered abstract fairness conditions. `scope` and `fairnessUnavailable` describe the known limitations of the supplied evidence.
///
/// `initial`, `source`, `edge` and `condition` are zero-based cursors into those observations. If a failure occurs, the cursor describes the first failed obligation.
/// `approvedEdges`, `approvedProbes` and `approvedConditions` record accepted checks. Rejected edge or condition positions use `-1` when there is no rejection.
///
/// ## Search steps
///
/// 1. `scanInitial` visits the initial snapshots first. The first disallowed mapping ends the check with `.initialFailure`.
/// 2. `scanEdge` visits each concrete edge in source-state and edge-list order. If its projected endpoints agree, the model accepts the stutter immediately.
/// 3. For a changing projection, `.probing` asks the driver whether an abstract successor matches. `answerTransition` accepts or rejects that exact edge.
/// 4. After every concrete edge passes, the model considers traversal-dependent behavior and the availability of abstract fairness evidence.
/// 5. `answerFairness` tests each abstract fairness condition in declaration order. The first concrete fair behavior that violates an abstract condition supplies a `.fairnessFailure`.
/// 6. If all conditions pass and no other limitation applies, `answerFairBehavior` checks whether any concrete fair behavior exists.
///
/// A missing snapshot from a VIEW or a fingerprint comparison prevents a positive refinement result after the available concrete checks pass.
/// A concrete failure remains decisive even when the scope is limited. `scopeLimit` orders traversal dependence, omitted VIEW snapshots, and omitted fingerprint snapshots.
/// `evidenceSelection` also gives a concrete failure priority over a specific missing-evidence result and a general scope limit in the report.
///
/// ## What the model checks
///
/// The invariants require all preceding initial snapshots, all concrete edges and all fairness conditions to pass before satisfaction.
/// They require a probe for every nonstuttering edge and preserve the first rejected position and reason. A stutter needs no abstract successor evaluation.
/// The scope claims distinguish a concrete counterexample from an unavailable proof, and a missing fair behavior from an inhabited one.
/// `terminates` requires the finite sequence of requested observations to end under `@Fair`. The driver supplies the abstract transition and fairness evidence and retains the actual counterexample.
@Fair
@TLAModel
package struct ProjectionReview {
    package enum Phase: String, CaseIterable, Sendable {
        case initials, edges, probing, fairness, fairBehavior, done
    }

    package enum Verdict: String, CaseIterable, Sendable {
        case pending, satisfied, initialFailure, transitionFailure, fairnessFailure
        case traversalContext, viewOmitted, fingerprintOmitted, fairnessUnavailable, noFairBehavior
    }

    package enum EvidenceSelection: String, CaseIterable, Sendable {
        case concreteFailure, specificUnavailable, scopeUnavailable, satisfied
    }

    package static func evidenceSelection(hasFailure: Bool, hasSpecificReason: Bool, scopeLimited: Bool) -> EvidenceSelection {
        hasFailure ? .concreteFailure : (hasSpecificReason ? .specificUnavailable : (scopeLimited ? .scopeUnavailable : .satisfied))
    }

    @Invariant var concreteRefinementEvidenceIsDecisive: Bool {
        [false, true].allSatisfy { failure in
            [false, true].allSatisfy { specific in
                [false, true].allSatisfy { scope in
                    let decision = Self.evidenceSelection(hasFailure: failure, hasSpecificReason: specific, scopeLimited: scope)
                    return (decision == .concreteFailure) == failure
                        && (decision == .specificUnavailable) == (!failure && specific)
                        && (decision == .scopeUnavailable) == (!failure && !specific && scope)
                        && (decision == .satisfied) == (!failure && !specific && !scope)
                }
            }
        }
    }

    package let initialAllowed: [Bool]
    package let offsets: [Int]
    package let targets: [Int]
    /// VIEW and fingerprint redirects are topology only. Keep the original concrete occurrence numbers.
    package let redirects: Set<Int>
    /// A number for each projected snapshot, equal exactly when the projections are equal.
    package let projections: [Int]
    package let fairnessCount: Int
    package let scope: ProjectionScope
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
    /// Number of processed slots, including rejected representatives and abstract stutters.
    private(set) package var approvedEdges: Int = 0
    private(set) package var approvedConditions: Int = 0

    /// The number of accepted transition probes, not counting stutters that need no query.
    private(set) package var approvedProbes: Int = 0
    /// The most recent negative observation, independent of the verdict the model publishes.
    private(set) package var rejectedEdge: Int = -1
    private(set) package var rejectedCondition: Int = -1
    /// Zero before a query about fair behavior, one when it exists and minus one when it does not.
    private(set) package var behaviorAnswer: Int = 0

    @Assumption var validGraph: Bool {
        let shape = offsets.count == projections.count + 1 && offsets[0] == 0
            && offsets[projections.count] == targets.count
        let ordered = shape && (0..<projections.count).allSatisfy { index in offsets[index] <= offsets[index + 1] }
        return ordered && (0..<targets.count).allSatisfy { index in
            targets[index] >= 1 && targets[index] <= projections.count
        } && fairnessCount >= 0 && (scope != .full || redirects.isEmpty)
            && redirects.allSatisfy { slot in slot >= 0 && slot < targets.count }
    }

    static func scopeLimit(traversal: Bool, view: Bool, fingerprint: Bool) -> ProjectionScope {
        traversal ? .traversal : (view ? .view : (fingerprint ? .fingerprint : .full))
    }

    static func scopeVerdict(_ scope: ProjectionScope) -> Verdict {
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
        } else if redirects.contains(edge) || projections[source] == projections[targets[edge] - 1] {
            approvedEdges += 1
            edge += 1
        } else {
            phase = .probing
        }
    }

    @Action mutating func answerTransition(allowed: Bool) throws {
        try #when(phase == .probing)
        rejectedEdge = allowed ? -1 : edge
        if allowed {
            approvedProbes += 1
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
        rejectedCondition = holds ? -1 : condition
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
        behaviorAnswer = exists ? 1 : -1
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

    /// Every retained move that changes the abstract state required a positive answer from the abstract machine.
    @Invariant var everyNonstutterWasProbed: Bool {
        approvedProbes == (0..<edge).filter { position in
            (0..<projections.count).contains { node in
                position >= offsets[node] && position < offsets[node + 1]
                    && !redirects.contains(position) && projections[node] != projections[targets[position] - 1]
            }
        }.count
    }

    /// A negative observation ends the run at that exact edge or fairness condition; a final fairness-behavior
    /// query must agree with the reported existence verdict. The cursor cannot silently approve a rejected answer.
    @Invariant var failedObservationsAreDecisive: Bool {
        (rejectedEdge == -1 ? verdict != .transitionFailure : verdict == .transitionFailure && rejectedEdge == edge)
            && (rejectedCondition == -1 ? verdict != .fairnessFailure : verdict == .fairnessFailure && rejectedCondition == condition)
            && ((behaviorAnswer == -1) == (verdict == .noFairBehavior))
            && (behaviorAnswer != 1 || verdict == .satisfied)
            && (verdict != .satisfied || fairnessCount == 0 || behaviorAnswer == 1)
    }

    @Invariant var onlyNonstutteringEdgesRequireProbe: Bool {
        (phase != .probing && verdict != .transitionFailure) || (
            source < projections.count && edge >= offsets[source] && edge < offsets[source + 1]
                && !redirects.contains(edge) && projections[source] != projections[targets[edge] - 1])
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

    @Invariant var redirectsNamePhysicalSlots: Bool {
        redirects == Set((0..<targets.count).filter { slot in redirects.contains(slot) })
    }

    @Invariant var satisfiedExhaustsEveryCheck: Bool {
        verdict != .satisfied || (initial == initialAllowed.count && edge == targets.count
            && source == projections.count && condition == fairnessCount && scope == .full && redirects.isEmpty)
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
