import SwiftTLA
import SwiftTLADeclarations

/// Decisions shared by the bounded engine models and live admission of candidates and messages.
@TLALibrary
package enum AdmissionRules {
    package static func temporalProbeRequired(excluded: Bool, collision: Bool) -> Bool { excluded || collision }
    package static func violation(failed: Bool, stopping: Bool) -> Bool { failed && stopping }
    package static func goal(reached: Bool, stopping: Bool) -> Bool { reached && stopping }

    package static func acceptsReply(operationMatches: Bool, recipientMatches: Bool) -> Bool {
        operationMatches && recipientMatches
    }

    package static func collides(retired: Bool, sameCaller: Bool, sameProcess: Bool, sameFamily: Bool) -> Bool {
        !retired && sameCaller && sameProcess && sameFamily
    }

    package static func retiresCaller(sameRole: Bool, sameCopy: Bool) -> Bool {
        sameRole && sameCopy
    }

    /// An overfill starting from empty is observable by NoQueueOverfill.
    package static func admitsBatch(before: Int, after: Int, capacity: Int) -> Bool {
        after <= before || before == 0 || after <= capacity
    }
}
