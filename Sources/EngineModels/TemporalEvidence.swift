import SwiftTLA
import SwiftTLAMacros

/// Decides what a retained state graph establishes about reachability and temporal claims.
///
/// ## Why this matters
///
/// The checker stores a graph of the states that it explored. Some checks use a projected identity or fingerprint comparison, so the retained graph can omit complete snapshots.
/// Property evaluations can also depend on a checking context that changes during traversal. A later analysis of the retained graph cannot reconstruct such a behavior in general.
///
/// A concrete witness remains decisive evidence of the property failure or goal occurrence that it shows.
/// An absence of a witness needs enough evidence about the unexplored or omitted behaviors before the report can claim satisfaction.
///
/// ## Decisions and evidence
///
/// `ReachabilityGraph.swift` supplies observed omission flags, traversal dependence, the lengths of concrete safety witnesses and the preliminary claim result.
/// `missingGoal` classifies an unreached goal as unreachable, not reached within VIEW, or not reached within this traversal.
/// An omitted VIEW has priority over fingerprint omissions and traversal dependence in the missing-goal classification.
///
/// `request` decides what temporal analysis still makes sense.
///
/// - Without traversal dependence or an outside-graph safety witness, the checker evaluates the retained temporal formula.
/// - With a safety witness outside the graph, the checker evaluates only the safety predicates on the retained graph. The prior witness already establishes a failure.
/// - With traversal-dependent behavior, the checker preserves an existing boundary witness or reports the result unavailable.
///
/// A boundary witness records a property failure at a candidate state outside the retained graph, such as a successor excluded by a state constraint.
/// The model takes the lengths of that prefix and the finite safety prefix found in the retained graph. Lengths count states.
/// `decision` retains the boundary witness unless the retained safety prefix exists and has an equal or smaller length.
/// If the retained result is satisfied or vacuous, omitted complete snapshots turn the result into unavailable. A VIEW omission takes priority over a fingerprint omission.
/// `identityIsValid` checks whether the traversal retains the concrete identity evidence required for a report or witness.
///
/// ## What the model checks
///
/// The invariants specify the missing-goal categories, the allowed request for each observed scope, and which of the two safety witnesses survives.
/// They require that omitted snapshots withhold an unsupported positive or vacuous result. They also require the available identity evidence for a request that needs it.
/// `decide` applies the generated helpers to one configuration of these observations. `terminates` requires that the assessment completes.
/// The typed paths, graph and actual property evaluations remain with the checker.
@Fair
@TLAModel
package struct TemporalEvidence {
    package enum MissingGoal: String, CaseIterable, Sendable {
        case unreachable, view, traversal
    }
    package enum Request: String, CaseIterable, Sendable {
        case evaluate, safetyOnly, preserveBoundary, unavailable
    }
    package enum Decision: String, CaseIterable, Sendable {
        case retainBoundary, retainResult, viewOmitted, fingerprintOmitted
    }

    package let traversal: Bool
    package let viewOmitted: Bool
    package let fingerprintOmitted: Bool
    package let hasBoundary: Bool
    package let boundaryLength: Int
    package let hasRetainedSafety: Bool
    package let retainedLength: Int
    package let satisfiedOrVacuous: Bool
    package let requiresIdentity: Bool
    package let identityAvailable: Bool

    private(set) package var missing: MissingGoal = .unreachable
    private(set) package var request: Request = .evaluate
    private(set) package var decision: Decision = .retainResult
    private(set) package var validIdentity: Bool = false
    private(set) package var finished: Bool = false

    package static func missingGoal(traversal: Bool, view: Bool, fingerprint: Bool) -> MissingGoal {
        view ? .view : (traversal || fingerprint ? .traversal : .unreachable)
    }

    /// The caller needs only evaluate safety predicates when an outside-graph finite witness already proves a
    /// violation. If the behavior depends on traversal context, it cannot evaluate a retained temporal formula.
    package static func request(traversal: Bool, hasBoundary: Bool) -> Request {
        traversal ? (hasBoundary ? .preserveBoundary : .unavailable) : (hasBoundary ? .safetyOnly : .evaluate)
    }

    package static func decision(hasBoundary: Bool, boundaryLength: Int, hasRetainedSafety: Bool, retainedLength: Int,
                                 satisfiedOrVacuous: Bool, view: Bool, fingerprint: Bool) -> Decision {
        hasBoundary && (!hasRetainedSafety || retainedLength > boundaryLength) ? .retainBoundary
            : (satisfiedOrVacuous && view ? .viewOmitted
                : (satisfiedOrVacuous && fingerprint ? .fingerprintOmitted : .retainResult))
    }

    package static func identityIsValid(required: Bool, available: Bool) -> Bool {
        !required || available
    }

    @Action mutating func decide() throws {
        try #when(!finished)
        missing = Self.missingGoal(traversal: traversal, view: viewOmitted, fingerprint: fingerprintOmitted)
        request = Self.request(traversal: traversal, hasBoundary: hasBoundary)
        decision = Self.decision(hasBoundary: hasBoundary, boundaryLength: boundaryLength, hasRetainedSafety: hasRetainedSafety,
            retainedLength: retainedLength, satisfiedOrVacuous: satisfiedOrVacuous, view: viewOmitted, fingerprint: fingerprintOmitted)
        validIdentity = Self.identityIsValid(required: requiresIdentity, available: identityAvailable)
        finished = true
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws { try #when(finished) }

    @Invariant var missingGoalRespectsSearchScope: Bool {
        !finished || ((missing == .unreachable) == (!viewOmitted && !fingerprintOmitted && !traversal)
            && (missing == .view) == viewOmitted
            && (missing == .traversal) == (!viewOmitted && (fingerprintOmitted || traversal)))
    }

    @Invariant var traversalPrecludesGraphAnalysis: Bool {
        !finished || ((request == .evaluate) == (!traversal && !hasBoundary)
            && (request == .safetyOnly) == (!traversal && hasBoundary)
            && (request == .preserveBoundary) == (traversal && hasBoundary)
            && (request == .unavailable) == (traversal && !hasBoundary))
    }

    @Invariant var shortestConcreteBoundaryIsRetained: Bool {
        !finished || ((decision == .retainBoundary) == (hasBoundary && (!hasRetainedSafety || retainedLength > boundaryLength)))
    }

    @Invariant var omittedSnapshotsWithholdProof: Bool {
        let boundaryWins = hasBoundary && (!hasRetainedSafety || retainedLength > boundaryLength)
        return !finished || boundaryWins || ((decision == .viewOmitted) == (satisfiedOrVacuous && viewOmitted)
            && (decision == .fingerprintOmitted) == (satisfiedOrVacuous && fingerprintOmitted && !viewOmitted)
            && (decision == .retainResult) == (!satisfiedOrVacuous || (!viewOmitted && !fingerprintOmitted)))
    }

    @Invariant var requiredIdentityMustBePresent: Bool {
        !finished || (validIdentity == (!requiresIdentity || identityAvailable))
    }

    @Temporal var terminates: TemporalProperty { .eventually(finished) }
}
