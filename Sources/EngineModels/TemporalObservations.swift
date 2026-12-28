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

    /// The caller needs only evaluate safety predicates when an outside-graph finite witness already proves a
    /// violation. If the behavior depends on traversal context, it cannot evaluate a retained temporal formula.
    package static func request(traversal: Bool, hasBoundary: Bool) -> TemporalRequest {
        traversal ? (hasBoundary ? .preserveBoundary : .unavailable) : (hasBoundary ? .safetyOnly : .evaluate)
    }

    package static func decision(hasBoundary: Bool, boundaryLength: Int, hasRetainedSafety: Bool, retainedLength: Int,
                                 satisfiedOrVacuous: Bool, view: Bool, fingerprint: Bool) -> TemporalDecision {
        hasBoundary && (!hasRetainedSafety || retainedLength > boundaryLength) ? .retainBoundary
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
