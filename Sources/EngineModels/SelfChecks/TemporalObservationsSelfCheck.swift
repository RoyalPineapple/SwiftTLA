import SwiftTLA
import SwiftTLAMacros

/// Check the actual retained-claim operators against the independent scope, identity and witness rules.
@Fair
@TLAModel
package struct TemporalObservationsSelfCheck {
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

    private(set) package var missing: GoalAbsence = .unreachable
    private(set) package var request: TemporalRequest = .evaluate
    private(set) package var decision: TemporalDecision = .retainResult
    private(set) package var validIdentity: Bool = false
    private(set) package var finished: Bool = false

    @Action mutating func decide() throws {
        try #when(!finished)
        missing = TemporalObservations.missingGoal(traversal: traversal, view: viewOmitted, fingerprint: fingerprintOmitted)
        request = TemporalObservations.request(traversal: traversal, hasBoundary: hasBoundary, leading: true)
        decision = TemporalObservations.decision(hasBoundary: hasBoundary, boundaryLength: boundaryLength,
            leafDifference: 0, earlierFairFailure: false, hasRetainedSafety: hasRetainedSafety,
            retainedLength: retainedLength, satisfiedOrVacuous: satisfiedOrVacuous, view: viewOmitted, fingerprint: fingerprintOmitted)
        validIdentity = TemporalObservations.identityIsValid(required: requiresIdentity, available: identityAvailable)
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

    @Invariant var earlierSiblingWins: Bool {
        TemporalObservations.request(traversal: false, hasBoundary: true, leading: false) == .evaluate
            && TemporalObservations.decision(hasBoundary: true, boundaryLength: boundaryLength, leafDifference: -1,
                earlierFairFailure: true, hasRetainedSafety: false, retainedLength: 0,
                satisfiedOrVacuous: false, view: viewOmitted, fingerprint: fingerprintOmitted) == .retainResult
            && TemporalObservations.decision(hasBoundary: true, boundaryLength: boundaryLength, leafDifference: -1,
                earlierFairFailure: false, hasRetainedSafety: true, retainedLength: retainedLength,
                satisfiedOrVacuous: false, view: viewOmitted, fingerprint: fingerprintOmitted) == .retainResult
            && TemporalObservations.decision(hasBoundary: true, boundaryLength: boundaryLength, leafDifference: 1,
                earlierFairFailure: false, hasRetainedSafety: true, retainedLength: retainedLength,
                satisfiedOrVacuous: false, view: viewOmitted, fingerprint: fingerprintOmitted) == .retainBoundary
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
