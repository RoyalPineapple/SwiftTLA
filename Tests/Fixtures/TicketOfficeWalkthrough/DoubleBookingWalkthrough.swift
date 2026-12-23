import SwiftTLA
import SwiftTLATesting
import Testing
import TicketOfficeWalkthrough

/// The Ticket Office walkthrough: the checker finds two owners of one seat, the trace replays through public `send`
/// and through the live purchase actor, and holding the seat before payment makes the same check hold.
@Suite("Find a double booking in Ticket Office")
struct DoubleBookingWalkthrough {
    /// Every action of the office, by the name the report prints for it.
    static let actions: [String: TicketOffice.Action] = Dictionary(uniqueKeysWithValues: [1, 2].flatMap { buyer in
        [TicketOffice.Action.begin(buyer: buyer), .approve(buyer: buyer), .decline(buyer: buyer)]
    }.map { (String(describing: $0), $0) })

    @Test("without a reservation two buyers book the one seat, and the trace replays on the live actor")
    func findsTheDoubleBooking() async throws {
        var found: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            found = try await #check(TicketOffice.self, configuration: .init(reserveFirst: false),
                                     maximumStates: 32)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("TicketOffice violated oneSeat.") }
        }
        let report = try #require(found)
        print(report)
        #expect(report.outcome == .violated("oneSeat"))
        let steps = try #require(report.trace).steps.dropFirst()
        let schedule = try steps.map { try #require(Self.actions[$0.action ?? ""]) }
        #expect(schedule.count == 4)

        var office = try TicketOffice.Machine.makeMachine(configuration: .init(reserveFirst: false))
        for action in schedule {
            try office.send(action)
        }
        #expect(office.state.booked == [1, 2])

        let live = try TicketOffice.PurchaseSession(configuration: .init(reserveFirst: false))
        for action in schedule {
            try await live.send(action)
        }
        let doubleBooked = await live.state
        #expect(doubleBooked.booked == [1, 2])
        #expect(doubleBooked.pending.isEmpty)
    }

    @Test("Bob finishes his purchase while Alice awaits approval, and both own the seat")
    func paymentRace() async throws {
        let office = try TicketOffice.PurchaseSession(configuration: .init(reserveFirst: false))
        try await office.purchase(for: 1) {
            try await office.purchase(for: 2) { true }
            return true
        }
        #expect(await office.state.booked == [1, 2])
    }

    @Test("holding the seat before payment: the check holds, and the live actor refuses the second hold")
    func holdTheSeatBeforePayment() async throws {
        let report = try await #check(TicketOffice.self, configuration: .init(reserveFirst: true),
                                      maximumStates: 32)
        print(report)
        #expect(report.outcome == .held)
        #expect(report.claims == ["oneSeat": .held])
        #expect(report.distinctStates == 5)
        #expect(report.transitions == 6)

        let office = try TicketOffice.PurchaseSession(configuration: .init(reserveFirst: true))
        try await office.send(.begin(buyer: 1))
        await #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "Another buyer holds the reservation")) {
            try await office.send(.begin(buyer: 2))
        }
        let held = await office.state
        #expect(held.pending == [1])
        #expect(held.booked.isEmpty)
        try await office.send(.approve(buyer: 1))
        let booked = await office.state
        #expect(booked.booked == [1])
        #expect(booked.pending.isEmpty)
    }
}
