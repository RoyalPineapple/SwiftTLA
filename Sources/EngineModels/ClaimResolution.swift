import SwiftTLA
import SwiftTLAMacros

/// Keep the caller's stop rules for the entire candidate. A finding and a request to
/// stop are different things. The driver records all findings as it observes them.
@TLAModel(outputs: ReviewDecision.self)
struct ClaimResolution {
    private(set) var stopOnViolation = false
    private(set) var stopOnReachability = false
    private(set) var pending = false

    @Action mutating func start(@In([false, true]) violations: Bool, @In([false, true]) goals: Bool) throws {
        try #when(!pending)
        stopOnViolation = violations
        stopOnReachability = goals
        pending = true
    }

    @Action mutating func resolve(@In([false, true]) reached: Bool, @In([false, true]) failed: Bool) throws {
        try #when(pending)
        pending = false
        if AdmissionRules.violation(failed: failed, stopping: stopOnViolation) {
            outputs.violation()
        } else if AdmissionRules.goal(reached: reached, stopping: stopOnReachability) {
            outputs.goal()
        } else {
            outputs.keepGoing()
        }
    }
}

@Outputs enum ReviewDecision: Hashable, Sendable {
    case violation, goal, keepGoing
}
