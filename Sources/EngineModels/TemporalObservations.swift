import SwiftTLA
import SwiftTLADeclarations

/// What can still be established from retained and excluded evidence.
@TLAShared
package enum GoalAbsence: String, CaseIterable, Hashable, Sendable {
    case unreachable, view, traversal
}

@TLAShared
package enum TemporalRequest: String, CaseIterable, Hashable, Sendable {
    case evaluate, safetyOnly, preserveBoundary, unavailable
}

@TLAShared
package enum TemporalDecision: String, CaseIterable, Hashable, Sendable {
    case retainBoundary, retainResult, viewOmitted, fingerprintOmitted
}

@TLALibrary
package enum TemporalObservations {
    package static func missingGoal(traversal: Bool, view: Bool, fingerprint: Bool) -> GoalAbsence {
        view ? .view : (traversal || fingerprint ? .traversal : .unreachable)
    }

    /// A leading raw failure rules out any fair witness with higher priority.
    /// Traversal-dependent evidence cannot support graph analysis.
    package static func request(traversal: Bool, hasBoundary: Bool, leading: Bool) -> TemporalRequest {
        traversal ? (hasBoundary ? .preserveBoundary : .unavailable) : (hasBoundary && leading ? .safetyOnly : .evaluate)
    }

    package static func decision(hasBoundary: Bool, boundaryLength: Int, leafDifference: Int,
                                 earlierFairFailure: Bool, hasRetainedSafety: Bool, retainedLength: Int,
                                 satisfiedOrVacuous: Bool, view: Bool, fingerprint: Bool) -> TemporalDecision {
        let earlier = leafDifference < 0 || (leafDifference == 0 && retainedLength <= boundaryLength)
        return hasBoundary && !earlierFairFailure && (!hasRetainedSafety || !earlier) ? .retainBoundary
            : (satisfiedOrVacuous && view ? .viewOmitted
                : (satisfiedOrVacuous && fingerprint ? .fingerprintOmitted : .retainResult))
    }

    package static func identityIsValid(required: Bool, available: Bool) -> Bool {
        !required || available
    }
}

@TLAShared
package enum ProjectionScope: String, CaseIterable, Hashable, Sendable {
    case full, traversal, view, fingerprint
}
