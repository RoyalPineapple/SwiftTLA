import SwiftTLA
import SwiftTLAMacros

/// One active candidate per worker. The driver evaluates only the requested claim and
/// hands back its observation. The last observation resolves the finding in the same step.
@TLAModel
struct ClaimReview {
    @Outputs enum Output: Hashable, Sendable {
        case reachability, invariants, temporal, violation, goal, keepGoing
    }

    @Owned private(set) var inspection = ClaimInspection()
    private(set) var stopOnViolation = false
    private(set) var stopOnReachability = false

    @Action mutating func begin(@In([false, true]) excluded: Bool, @In([false, true]) redirected: Bool,
                                @In([false, true]) violations: Bool, @In([false, true]) goals: Bool) throws {
        try inspection.begin(excluded: excluded, redirected: redirected)
        stopOnViolation = violations
        stopOnReachability = goals
    }

    @Action mutating func observedGoal(@In([false, true]) found: Bool) throws {
        try inspection.goal(found: found)
    }

    @Action mutating func safety(@In([false, true]) violation: Bool) throws {
        try inspection.safety(violation: violation)
    }

    @Action mutating func probed(@In([false, true]) violation: Bool) throws {
        try inspection.probed(violation: violation)
    }

    @Outputs(of: \Self.inspection)
    private mutating func inspected(_ output: ClaimInspection.Output) {
        switch output {
        case .reachability: outputs.reachability()
        case .invariants: outputs.invariants()
        case .temporal: outputs.temporal()
        case .complete(let reached, let failed):
            if AdmissionRules.violation(failed: failed, stopping: stopOnViolation) {
                outputs.violation()
            } else if AdmissionRules.goal(reached: reached, stopping: stopOnReachability) {
                outputs.goal()
            } else {
                outputs.keepGoing()
            }
        }
    }

    /// The start request clears the previous candidate's replies before asking the caller.
    @Invariant var beginsWithoutAnswers: Bool {
        inspection.phase != .reachability || (!inspection.reached && !inspection.failed && !inspection.probeRan)
    }
}
