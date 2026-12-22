import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct TicketDesk {
    private(set) var issued = 0

    @Action mutating func issue() -> Int {
        issued = 1
        return 1
    }
}

@Outputs enum TicketClientOut: Hashable, Sendable { case served }

/// Asks the desk for a ticket once, then says it was served.
@Fair @TLAModel(outputs: TicketClientOut.self)
struct TicketClient {
    @Linked var desk: TicketDesk
    private(set) var ticket = 0

    @Process private mutating func ask() async throws {
        ticket = try await desk.issue()
        outputs.served()
    }
}

/// Opens a client, then once removes it and opens a new one under the same id in one step: before the first was
/// served, or after. The new client starts fresh and is served again.
@TLAModel
struct TicketHall {
    @Linked var desk = TicketDesk()
    @Linked var clients: [MemberID<TicketClient>: TicketClient] = [:]
    private(set) var served = false
    private(set) var reopenedEarly = false
    private(set) var reopenedLate = false
    private(set) var servedAgain = false

    @Action mutating func open(_ id: MemberID<TicketClient>) throws {
        try #when($clients[id] == nil && !reopenedEarly && !reopenedLate)
        $clients.insert(TicketClient(desk: \Self.$desk), forKey: id)
    }

    @Action mutating func reopen(_ id: MemberID<TicketClient>) throws {
        try #when($clients[id] != nil && !reopenedEarly && !reopenedLate)
        $clients.removeValue(forKey: id)
        $clients.insert(TicketClient(desk: \Self.$desk), forKey: id)
        if served {
            reopenedLate = true
        } else {
            reopenedEarly = true
        }
    }

    @Outputs(of: \Self.$clients)
    private mutating func clientSaid(_ output: TicketClientOut, from id: MemberID<TicketClient>) {
        switch output {
        case .served:
            if reopenedEarly || reopenedLate {
                servedAgain = true
            } else {
                served = true
            }
        }
    }

    @Reachable var freshAfterEarlyReopen: Bool { reopenedEarly && servedAgain }
    @Reachable var freshAfterLateReopen: Bool { reopenedLate && servedAgain }
}

@TLAModel
struct ProgressVisit {
    private(set) var visits = 0

    @Process private static func run() async throws {
        try await arrive()
    }

    @Step private mutating func arrive() { visits += 1 }
}

/// Each fair tick either counts or only flips `noise`. Fairness on `count` asks for a counting tick, so the count
/// reaches two; fairness over every variable would accept a run of noise. The owned visit has a process.
@TLAModel
struct ProjectedTicker {
    @Owned private(set) var visit = ProgressVisit()
    private(set) var count = 0
    private(set) var noise = false

    @Fair(on: \Self.count) @Action mutating func tick() throws {
        let pick = try #oneOf(0...1)
        if pick == 0 {
            if count < 2 { count += 1 }
        } else {
            noise = !noise
        }
    }

    @Temporal var counted: TemporalProperty { .eventually(count == 2) }
}

/// The hall, its desk and its clients held by an outer model.
@TLAModel
struct NestedTicketStore {
    @Owned private(set) var hall = TicketHall()

    @Action mutating func open(_ id: MemberID<TicketClient>) throws { try hall.open(id) }
    @Action mutating func reopen(_ id: MemberID<TicketClient>) throws { try hall.reopen(id) }

    @Reachable var freshAfterEarlyReopen: Bool { hall.reopenedEarly && hall.servedAgain }
    @Reachable var freshAfterLateReopen: Bool { hall.reopenedLate && hall.servedAgain }
}
