import SwiftTLA
import SwiftTLAMacros

/// One process counts to two with `tick`, then runs `close`. `close` reads `position` in the author's own method, so it
/// records `true` only if the machine loaded where the process stands. The invariant reads `position == .finished`.
@TLAModel
struct FinishedPositionModel {
    private(set) var count = 0
    private(set) var closedAtClose = false

    @Process
    private static func run() async throws {
        while try await tick() {}
        try await close()
    }

    @Step private mutating func tick() -> Bool {
        let more = count < 2
        if more { count += 1 }
        return more
    }

    @Step private mutating func close() {
        closedAtClose = position == .close
    }

    @TLAName("ClosedWhenFinished") @Invariant var closedWhenFinished: Bool {
        position != .finished || (closedAtClose && count == 2)
    }
}

/// `watch` asks in its own method whether `take` could run: ticket 1 only while nobody took it, and ticket 3 never,
/// because 3 is not in `take`'s domain.
@TLAModel
struct EnabledTicketModel {
    private(set) var taken: Set<Int> = []
    private(set) var watched = 0

    var tickets: Set<Int> { Set([1, 2]) }

    @TLAName("Take") @Action mutating func take(@In(\Self.tickets) ticket: Int) throws {
        try require(!taken.contains(ticket))
        taken.insert(ticket)
    }

    @TLAName("Watch") @Action mutating func watch() throws {
        try require(watched < 2 && isEnabled(.action(.take(ticket: 1))) && !isEnabled(.action(.take(ticket: 3))))
        watched += 1
    }
}
