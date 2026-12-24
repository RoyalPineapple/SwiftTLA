import SwiftTLA
import SwiftTLAMacros

// A turn that returns `.pending` and changes nothing is not a step: the process waits. The export, the checker and
// the app's machine agree. `PendingTurnTests` checks the machine and `PendingTurnTLCTests` checks TLC on the export.

/// After `flip` makes an output, a waiting `grab` that changed nothing must not count as a step of the process. If it
/// did, it would satisfy the process's strong fairness while `open` is false.
@TLAModel
struct PendingAfterOutput {
    @Outputs enum Output: Hashable, Sendable { case flipped }
    private(set) var open = false
    private(set) var done = false

    @Fair @Action mutating func flip() {
        open = !open
        outputs.flipped()
    }

    @Fair(.strong) @Process private static func taker() async throws {
        try await grab()
    }

    @Step private mutating func grab() -> Progress<Void> {
        guard open else { return .pending }
        done = true
        return .completed()
    }

    @Eventually var finishes: Bool { done }
}

/// An owned member that waits at `.pending` leaves the holder's inputs open.
@TLAModel
struct PendingOwnedMember {
    @TLAModel
    struct Door {
        private(set) var open = false

        @Action mutating func unlock() throws {
            try #when(!open)
            open = true
        }

        @Process private static func run() async throws {
            try await waitOpen()
        }

        @Step private mutating func waitOpen() -> Progress<Void> {
            guard open else { return .pending }
            return .completed()
        }
    }

    @Owned private(set) var door = Door()

    @Action mutating func unlock() throws {
        try door.unlock()
    }

    @Reachable var opened: Bool { door.open }
}

/// The same wait in a model of its own: an input interleaves with it, and `send` returns once the process waits.
@TLAModel
struct PendingLoneWait {
    private(set) var open = false
    private(set) var pokes = 0

    @Action mutating func poke() throws {
        try #when(pokes < 2)
        pokes += 1
    }

    @Action mutating func unlock() throws {
        try #when(!open)
        open = true
    }

    @Process private static func run() async throws {
        try await waitOpen()
    }

    @Step private mutating func waitOpen() -> Progress<Void> {
        guard open else { return .pending }
        return .completed()
    }
}

/// A pending turn whose only change is an output is a step: it makes progress.
@TLAModel
struct PendingAnnouncer {
    @Outputs enum AnnouncerOut: Hashable, Sendable { case announced }
    private(set) var quiet = true

    @Process private static func run() async throws {
        try await announce()
    }

    @Step private func announce() -> Progress<Void> {
        outputs.announced()
        return .pending
    }
}

@TLAModel
struct PendingAnnouncementListener {
    @Owned private(set) var announcer = PendingAnnouncer()
    private(set) var heard = false

    @Outputs(of: \Self.announcer)
    private mutating func announced(_ output: PendingAnnouncer.AnnouncerOut) {
        switch output {
        case .announced: heard = true
        }
    }

    @Eventually var hears: Bool { heard }
}
