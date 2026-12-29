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

    /// Reserve the whole publication against the source, without counting a future removal.
    package static func hasRoom(queued: Int, adding: Int, reserved: Int, capacity: Int) -> Bool {
        queued >= 0 && queued <= capacity && reserved >= 0 && reserved <= capacity - queued
            && adding >= 0 && adding <= capacity - queued - reserved
    }
}
