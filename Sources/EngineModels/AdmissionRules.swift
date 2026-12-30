import SwiftTLA
import SwiftTLADeclarations

@TLAShared
package enum DrainWake: String, CaseIterable, Hashable, Sendable {
    case launch, keep, park
}

/// Equality observations for one physical ticket relative to the proposed wait.
/// Resolve liveness in that ticket's own pool before comparing across endpoints.
@TLAShared
package struct WaitingCaller: Hashable, Sendable {
    package let live: Bool
    package let sameRoles: Bool
    package let sameCopies: Bool
    package let sameProcess: Bool
    package let sameFamily: Bool
}

/// Decisions shared by the bounded engine models and the running app.
@TLALibrary
package enum AdmissionRules {
    /// Reconcile membership before testing readiness. Disabled turns are still present.
    package static func reconcile(_ present: [Int], in order: [Int]) -> [Int] {
        order.filter { turn in present.contains(turn) } + present.filter { turn in !order.contains(turn) }
    }

    /// The actor supplies the reservation from its task handle. A fresh arrival
    /// joins the existing drain until that drain has observed quiet.
    package static func wake(reserved: Bool, work: Bool) -> DrainWake {
        work ? (reserved ? DrainWake.keep : DrainWake.launch) : DrainWake.park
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

    package static func collides(retired: Bool, sameCaller: Bool, sameProcess: Bool, sameFamily: Bool) -> Bool {
        !retired && sameCaller && sameProcess && sameFamily
    }

    package static func sameInvocation(_ caller: WaitingCaller) -> Bool {
        caller.live && caller.sameRoles && caller.sameCopies && caller.sameProcess && caller.sameFamily
    }

    /// The process remains suspended when a request becomes a saved answer.
    /// Neither the suspension site nor the chosen service identifies a new process.
    package static func hasOutstandingCall(requests: [WaitingCaller], ready: [WaitingCaller]) -> Bool {
        requests.contains { caller in Self.sameInvocation(caller) }
            || ready.contains { caller in Self.sameInvocation(caller) }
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
