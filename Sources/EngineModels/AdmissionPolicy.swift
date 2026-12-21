import SwiftTLA
import SwiftTLAMacros

/// Decides which checks a candidate state needs and whether the checker can retain it.
///
/// ## Why this matters
///
/// The checker visits possible states of an authored Swift model. Each state can reach other states through its actions.
/// A state is a candidate until the checker decides whether to add it to the search graph.
/// A constraint can exclude a candidate from the graph. The candidate can still expose a property violation.
///
/// Consider a state with `x == 3`, where a constraint excludes any value above two.
/// An action can reach that state from an accepted state. The checker still tests the applicable claims at the excluded state.
/// The candidate does not become a new node in the graph.
///
/// ## Inputs and decisions
///
/// The driver in `MachineValidation.swift` supplies observations about the candidate. They include identity, constraints, and claim results.
/// This model makes the decisions through static helpers that the driver calls. `decide` applies the same helpers to a configuration for model checks.
/// `MachineSimulation.swift` also uses the helper for the order of its sampled claims and to decide whether to test the state constraint.
///
/// A VIEW defines a search identity that can combine different complete snapshots into one representative state.
/// A fingerprint is a 64-bit hash that the checker can use as the search identity for a complete snapshot.
/// Two unequal snapshots can share a fingerprint.
///
/// The order of evaluation depends on the search mode and the observations.
///
/// - For an initial candidate with a VIEW, the checker tests the state constraint and looks up the identity before repeated claim checks.
/// - For an ordinary initial candidate, claim checks follow the state constraint and precede the identity lookup.
/// - If an action constraint excludes a successor, the checker tests its boundary claims without looking up its identity.
/// - If a VIEW is active, the state constraint precedes the successor identity lookup.
/// - A known identity with the same snapshot keeps the existing edge without new property checks.
/// - A known VIEW identity with a different snapshot keeps the representative and probes temporal safety on the concrete arrival.
/// - A fingerprint collision with a different snapshot still needs concrete property checks.
///
/// `BeforeIdentity` specifies the next operation before a lookup. `AfterIdentity` specifies the operation after it.
/// `exhaustiveClaims` gives reachability, invariant and, for excluded or redirected arrivals, temporal safety checks in that order.
/// `sampledClaims` gives invariant and temporal safety checks for a sample. Random sampling has no reachability obligation.
/// `decisiveFinding` gives a violation priority over reachability when the selected stop rules apply.
///
/// The fingerprint helper selects an exact comparison for a VIEW, a caller-defined machine, or a platform without 64-bit words.
/// `requestedExact` also selects exact comparison. Otherwise a generated machine can use fingerprints.
/// `canAdmitIdentity` admits an identity only if the constraint passes and the search has never admitted that identity.
///
/// ## What the model checks
///
/// The invariants state the expected decision for each supplied observation. They check claim order, boundary probes, identity mode, and priority of decisive findings.
/// They also check that the sampled path gives safety failures priority over admission and that excluded arrivals still receive evaluation checks when necessary.
/// The configuration holds one set of observations. `decide` makes one decision and sets `finished`.
/// Under `@Fair`, `terminates` requires that the decision completes. The typed snapshot values and the actual claim evaluation remain with the driver.
@Fair
@TLAModel
package struct AdmissionPolicy {
    package enum BeforeIdentity: String, CaseIterable, Sendable {
        case actionBoundary, stateConstraint, lookup
    }

    package enum AfterIdentity: String, CaseIterable, Sendable {
        case retain, probeAndRetain, inspect
    }

    package enum Claim: String, CaseIterable, Sendable {
        case reachability, invariant, temporal
    }

    package enum Finding: String, CaseIterable, Sendable {
        case keepGoing, violation, reachability
    }

    package enum Sampled: String, CaseIterable, Sendable {
        case violation, actionBoundary, stateConstraint
    }

    package let usesView: Bool
    package let actionPermitted: Bool
    package let stateAdmitted: Bool
    package let knownIdentity: Bool
    package let redirected: Bool
    package let failed: Bool
    package let reached: Bool
    package let stopOnViolation: Bool
    package let stopOnReachability: Bool
    package let generated: Bool
    package let word64: Bool
    package let requestedExact: Bool

    private(set) package var viewFirst: Bool = false
    private(set) package var checkInitial: Bool = false
    private(set) package var beforeIdentity: BeforeIdentity = .lookup
    private(set) package var afterIdentity: AfterIdentity = .inspect
    private(set) package var claims: [Claim] = []
    private(set) package var finding: Finding = .keepGoing
    private(set) package var sampled: Sampled = .stateConstraint
    private(set) package var fingerprint: Bool = false
    private(set) package var finished: Bool = false

    static func identityBeforeInitialClaims(view: Bool) -> Bool { view }

    static func initialClaimsRequired(view: Bool, admitted: Bool, known: Bool) -> Bool {
        !view || !admitted || !known
    }

    // A view's constraint runs before consulting identity. Excluded action candidates are always checked at the
    // boundary, irrespective of the view and without evaluating a state constraint or identity.
    static func successorBeforeIdentity(permitted: Bool, view: Bool) -> BeforeIdentity {
        !permitted ? BeforeIdentity.actionBoundary : (view ? BeforeIdentity.stateConstraint : BeforeIdentity.lookup)
    }

    // A known exact state needs no repeated checks. A redirected view edge keeps the representative but probes
    // temporal safety on the concrete arrival. Fingerprint collisions still need its concrete property checks.
    static func successorAfterIdentity(view: Bool, known: Bool, collision: Bool) -> AfterIdentity {
        !known ? .inspect : (!collision ? .retain : (view ? .probeAndRetain : .inspect))
    }

    static func temporalProbeRequired(excluded: Bool, collision: Bool) -> Bool {
        AdmissionRules.temporalProbeRequired(excluded: excluded, collision: collision)
    }

    static func exhaustiveClaims(excluded: Bool, collision: Bool) -> [Claim] {
        Self.temporalProbeRequired(excluded: excluded, collision: collision)
            ? [Claim.reachability, Claim.invariant, Claim.temporal] : [Claim.reachability, Claim.invariant]
    }

    static func sampledClaims() -> [Claim] { [Claim.invariant, Claim.temporal] }

    static func decisiveFinding(failed: Bool, reached: Bool, stopOnViolation: Bool, stopOnReachability: Bool) -> Finding {
        AdmissionRules.violation(failed: failed, stopping: stopOnViolation) ? Finding.violation
            : (AdmissionRules.goal(reached: reached, stopping: stopOnReachability) ? Finding.reachability : Finding.keepGoing)
    }

    static func sampledAfterClaims(failed: Bool, permitted: Bool) -> Sampled {
        failed ? Sampled.violation : (permitted ? Sampled.stateConstraint : Sampled.actionBoundary)
    }

    static func usesFingerprint(view: Bool, generated: Bool, word64: Bool, requestedExact: Bool) -> Bool {
        !view && generated && word64 && !requestedExact
    }

    static func canAdmitIdentity(admitted: Bool, known: Bool) -> Bool { admitted && !known }

    static func stopsOnEvaluationFailure(stopOnViolation: Bool, retainsGraph: Bool) -> Bool { stopOnViolation || retainsGraph }

    static func needsExcludedEvaluation(alreadyInspected: Bool) -> Bool { !alreadyInspected }

    static func needsFailingArrivalEvaluation(excluded: Bool, failed: Bool, stopOnViolation: Bool) -> Bool {
        !excluded && failed && stopOnViolation
    }

    @Action mutating func decide() throws {
        try #when(!finished)
        viewFirst = Self.identityBeforeInitialClaims(view: usesView)
        checkInitial = Self.initialClaimsRequired(view: usesView, admitted: stateAdmitted, known: knownIdentity)
        beforeIdentity = Self.successorBeforeIdentity(permitted: actionPermitted, view: usesView)
        afterIdentity = Self.successorAfterIdentity(view: usesView, known: knownIdentity, collision: redirected)
        claims = Self.exhaustiveClaims(excluded: !actionPermitted || !stateAdmitted, collision: redirected)
        finding = Self.decisiveFinding(failed: failed, reached: reached, stopOnViolation: stopOnViolation,
                                       stopOnReachability: stopOnReachability)
        sampled = Self.sampledAfterClaims(failed: failed, permitted: actionPermitted)
        fingerprint = Self.usesFingerprint(view: usesView, generated: generated, word64: word64, requestedExact: requestedExact)
        finished = true
    }

    @Invariant var initialOrderAndChecksAreComplete: Bool {
        !finished || (viewFirst == usesView && (!checkInitial == (usesView && stateAdmitted && knownIdentity)))
    }

    @Invariant var actionBoundaryPrecedesOtherChecks: Bool {
        !finished || ((beforeIdentity == BeforeIdentity.actionBoundary) == !actionPermitted
            && (beforeIdentity == BeforeIdentity.stateConstraint) == (actionPermitted && usesView))
    }

    @Invariant var knownViewCollisionOnlyProbes: Bool {
        !finished || ((afterIdentity == .probeAndRetain) == (knownIdentity && redirected && usesView)
            && (afterIdentity == .retain) == (knownIdentity && !redirected)
            && (afterIdentity == .inspect) == (!knownIdentity || (redirected && !usesView)))
    }

    @Invariant var claimsKeepTheirOrderAndBoundaryProbe: Bool {
        !finished || (claims.count >= 2 && claims[0] == Claim.reachability && claims[1] == Claim.invariant
            && ((!actionPermitted || !stateAdmitted || redirected)
                ? claims.count == 3 && claims[2] == Claim.temporal : claims.count == 2))
    }

    @Invariant var violationPrecedesReachability: Bool {
        !finished || ((finding == Finding.violation) == (failed && stopOnViolation)
            && (finding == Finding.reachability) == (!(failed && stopOnViolation) && reached && stopOnReachability))
    }

    @Invariant var rawSampleFailurePrecedesAdmission: Bool {
        !finished || ((sampled == Sampled.violation) == failed
            && (sampled == Sampled.stateConstraint) == (!failed && actionPermitted)
            && (sampled == Sampled.actionBoundary) == (!failed && !actionPermitted))
    }

    @Invariant var fingerprintRequiresCompatibleIdentity: Bool {
        !finished || (fingerprint == (!usesView && generated && word64 && !requestedExact))
    }

    @Invariant var probesAndAdmissionsAreIndependent: Bool {
        Self.canAdmitIdentity(admitted: stateAdmitted, known: knownIdentity) == (stateAdmitted && !knownIdentity)
            && Self.needsExcludedEvaluation(alreadyInspected: knownIdentity) == !knownIdentity
            && Self.needsFailingArrivalEvaluation(excluded: !stateAdmitted, failed: failed, stopOnViolation: stopOnViolation)
                == (stateAdmitted && failed && stopOnViolation)
            && Self.sampledClaims() == [Claim.invariant, Claim.temporal]
            && Self.stopsOnEvaluationFailure(stopOnViolation: stopOnViolation, retainsGraph: knownIdentity)
                == (stopOnViolation || knownIdentity)
    }

    @Temporal var terminates: TemporalProperty { .eventually(finished) }
}
