import SwiftTLA
import SwiftTLADeclarations

@TLAShared
package enum DrainWake: String, CaseIterable, Hashable, Sendable {
    case launch, keep, park
}

/// Decisions shared by the bounded engine models and the running app.
@TLALibrary
package enum AdmissionRules {
    /// Reconcile membership before testing readiness. Disabled turns are still present.
    package static func reconcile(_ present: [Int], in order: [Int]) -> [Int] {
        order.filter { turn in present.contains(turn) } + present.filter { turn in !order.contains(turn) }
    }

    /// Actor admissions leave only linked runners for the drain. A reply
    /// taken by the parent can run now even though it is exempt from settling.
    package static func eligible(_ turn: Int, actorAdmission: Bool, runners: [Set<Int>]) -> Bool {
        !actorAdmission || !runners.contains { group in group.contains(turn) }
    }

    /// The actor supplies its task reservation and the presence of linked
    /// runners. An arrival cannot retire an outstanding drain even if the
    /// final linked copy has left. Only the drain itself can release it.
    package static func wake(reserved: Bool, linked: Bool, completed: Bool) -> DrainWake {
        completed ? DrainWake.park : (reserved ? DrainWake.keep : (linked ? DrainWake.launch : DrainWake.park))
    }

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

    /// Check one physical request or saved answer. A different suspension
    /// site or service does not make this a different process.
    package static func permitsWait(live: Bool, samePath: Bool, sameProcess: Bool, sameFamily: Bool) -> Bool {
        !(live && samePath && sameProcess && sameFamily)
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
