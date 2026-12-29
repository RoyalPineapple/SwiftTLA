import SwiftTLA
import SwiftTLADeclarations

/// Decisions shared by the bounded engine models and the running app.
@TLALibrary
package enum AdmissionRules {
    /// The first turn of `order` that is ready, or zero when none is.
    package static func firstReady(_ ready: [Int], in order: [Int]) -> Int {
        let candidates = order.filter { turn in ready.contains(turn) }
        return candidates.isEmpty ? 0 : candidates[0]
    }

    /// Move the selected turn to the back and preserve the relative order of all other turns.
    package static func afterRunning(_ turn: Int, in order: [Int]) -> [Int] {
        order.filter { other in other != turn } + [turn]
    }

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
