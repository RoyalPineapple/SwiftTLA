@testable import DoorClient
import Foundation
import RelayKit
import SwiftTLA
import SwiftTLATesting
import Testing

// Specialize.Init. Each argument is one independent stock, amount, ticket, capacity and encoding.
private struct Offer: Sendable {
    enum Encoding: Int, CaseIterable, Sendable {
        case primary = 3
        case reserve = 7
    }

    let stock: Int
    let amount: Int
    let ticket: Int?
    let capacity: Int
    let encoding: Encoding

    static let addressed = rows(tickets: [1, 2])
    static let unaddressed = rows(tickets: [nil])

    private static func rows(tickets: [Int?]) -> [Offer] {
        Encoding.allCases.flatMap { encoding in
            (0...2).flatMap { stock in
                (1...2).flatMap { amount in
                    tickets.flatMap { ticket in
                        (1...3).map { capacity in
                            Offer(stock: stock, amount: amount, ticket: ticket, capacity: capacity, encoding: encoding)
                        }
                    }
                }
            }
        }
    }
}

// Each leg reports its own observation. A missing edge is a decision only
// after a successful post and a complete attempt at that precise occurrence.
private func record(_ leg: String, _ code: Int, _ stock: Int, _ capacity: Int,
                    _ amount: Int, _ ticket: Int?, _ delivered: Bool) {
    let destination = ticket.map { String($0) } ?? "None"
    let answer = delivered ? "reached" : "notReached"
    print("R3\t\(leg)\t\(code)\t\(stock)\t\(capacity)\t\(amount)\t\(destination)\treached\t\(answer)")
}

@Test(arguments: Offer.addressed)
private func addressedDelivery(_ offer: Offer) throws {
    try specialize(offer)
}

@Test(arguments: Offer.unaddressed)
private func ownerEventWithoutReply(_ offer: Offer) throws {
    try specialize(offer)
}

private func specialize(_ offer: Offer) throws {
    let encoded = offer.encoding.rawValue + offer.stock
    switch offer.encoding {
    case .primary:
        let room = Stockroom(receiver: Inventory(initial: encoded),
                             inbox: .init(capacity: 1), outbox: .init(capacity: offer.capacity),
                             offers: [.take(amount: 1), .take(amount: 2)], tickets: [nil, 1, 2])
        try verify(room, offer, stock: { $0.encoded - 3 }, take: { .take(amount: $0) },
                   requested: { switch $0 { case .take(let n): n } },
                   event: { switch $0 { case .notice(let n): n } },
                   reply: { switch $0 { case .take(let n): n } })
    case .reserve:
        let room = ReserveRoom(receiver: ReserveInventory(initial: encoded),
                               inbox: .init(capacity: 1), outbox: .init(capacity: offer.capacity),
                               offers: [.take(amount: 1), .take(amount: 2)], tickets: [nil, 1, 2])
        try verify(room, offer, stock: { $0.encoded - 7 }, take: { .take(amount: $0) },
                   requested: { switch $0 { case .take(let n): n } },
                   event: { switch $0 { case .notice(let n): n } },
                   reply: { switch $0 { case .take(let n): n } })
    }
}

private func verify<M: SwiftTLA.Model>(
    _ initial: Courier<M>, _ offer: Offer,
    stock: (M) -> Int, take: (Int) -> M.Input, requested: (M.Input) -> Int,
    event: (M.Output) -> Int, reply: (M.Reply) -> Int
) throws where Courier<M>: _LinkedComposable & _HeldFields, Courier<M>.HeldModel == Courier<M> {
    var room = initial
    let turn = try #require(room._turnList.first { Courier<M>._linkedName($0) == "deliver" })

    func send(_ amount: Int, ticket: Int?, available: Int) throws {
        try room.step(.post(input: take(amount), ticket: ticket))
        try #require(room.inbox.pending.count == 1)
        let head = try #require(room.inbox.pending.first)
        #expect(head.ticket == ticket)
        #expect(requested(head.input) == amount)
        #expect(room.outbox.pending.isEmpty)
        #expect(stock(room.receiver) == available)

        let before = room.structuralIdentity
        let accepted = room._take(turn)
        if available == offer.stock {
            record("direct", offer.encoding.rawValue, available, offer.capacity, amount, ticket, accepted)
        }
        // Specialize.Expected reserves one slot for the event and one for the reply.
        // An unaddressed request publishes only the event.
        let batch = ticket == nil ? 1 : 2
        if amount > available || offer.capacity < batch {
            #expect(!accepted)
            let intact = room.structuralIdentity == before
            #expect(intact)
            try #require(room.inbox.pending.count == 1)
            let kept = try #require(room.inbox.pending.first)
            #expect(kept.ticket == ticket)
            #expect(requested(kept.input) == amount)
            #expect(stock(room.receiver) == available)
            #expect(room.outbox.pending.isEmpty)
            return
        }

        try #require(accepted)
        #expect(room.inbox.pending.isEmpty)
        #expect(stock(room.receiver) == available - amount)
        try #require(room.outbox.pending.count == batch)
        guard case .event(let emitted) = try room.drain() else {
            Issue.record("Expected an owner event first")
            return
        }
        #expect(event(emitted) == amount)
        if let ticket {
            guard case .reply(let address, let response) = try room.drain() else {
                Issue.record("The second publication must be the reply")
                return
            }
            #expect(address == ticket)
            #expect(reply(response) == available - amount)
        }
        #expect(room.outbox.pending.isEmpty)
        #expect(room.inbox.pending.isEmpty)
    }

    try send(offer.amount, ticket: offer.ticket, available: offer.stock)
    if offer.amount <= offer.stock && offer.capacity >= (offer.ticket == nil ? 1 : 2) {
        // Reuse the same process. An exhausted receiver leaves the second request in place.
        try send(1, ticket: offer.ticket.map { 3 - $0 }, available: offer.stock - offer.amount)
    }
}

/// One checked row is the first delivery attempt after a single post. Neither
/// drain nor a later request can stand in for that particular transition.
@Test private func nativeTicketRelation() throws {
    var starts = 0
    var offered = 0
    var delivered = 0
    for encoding in Offer.Encoding.allCases {
        for stock in 0...2 {
            for capacity in 1...3 {
                let initial = encoding.rawValue + stock
                let accepted: Int
                switch encoding {
                case .primary:
                    let machines = try Stockroom.Machine.initialMachines(configuration: .init(
                        offers: [.take(amount: 1), .take(amount: 2)], tickets: [nil, 0, 1, 2],
                        receiver: .init(initial: initial), inbox: .init(capacity: 1), outbox: .init(capacity: capacity)))
                    accepted = try verifyEdges(machines, seed: initial, stock: stock, capacity: capacity,
                        room: { $0 }, encoded: { $0.encoded }, post: { ._input_post(.post(input: .take(amount: $0), ticket: $1)) },
                        deliver: ._inside_self(.deliver),
                        amount: { switch $0 { case .take(let n): n } },
                        event: { switch $0 { case .notice(let n): n } },
                        reply: { switch $0 { case .take(let n): n } })
                case .reserve:
                    let machines = try ReserveRoom.Machine.initialMachines(configuration: .init(
                        offers: [.take(amount: 1), .take(amount: 2)], tickets: [nil, 0, 1, 2],
                        receiver: .init(initial: initial), inbox: .init(capacity: 1), outbox: .init(capacity: capacity)))
                    accepted = try verifyEdges(machines, seed: initial, stock: stock, capacity: capacity,
                        room: { $0 }, encoded: { $0.encoded }, post: { ._input_post(.post(input: .take(amount: $0), ticket: $1)) },
                        deliver: ._inside_self(.deliver),
                        amount: { switch $0 { case .take(let n): n } },
                        event: { switch $0 { case .notice(let n): n } },
                        reply: { switch $0 { case .take(let n): n } })
                }
                #expect(accepted == stock * (capacity == 1 ? 1 : 3))
                starts += 1
                offered += 6
                delivered += accepted
            }
        }
    }
    #expect(starts == 18)
    #expect(offered == 108)
    #expect(delivered == 42)
    #expect(offered - delivered == 66)
}

private func verifyEdges<S: SystemSpecification, M: SwiftTLA.Model>(
    _ starts: [SystemMachine<S>], seed: Int, stock: Int, capacity: Int, room: (S.Model) -> Courier<M>,
    encoded: (M) -> Int, post: (Int, Int?) -> S.Action, deliver: S.Action,
    amount: (M.Input) -> Int, event: (M.Output) -> Int, reply: (M.Reply) -> Int
) throws -> Int where Courier<M>: _HeldFields, Courier<M>.HeldModel == Courier<M> {
    try #require(starts.count == 1)
    let root = try #require(starts.first)
    let before = try room(root._systemModelForStep())
    #expect(encoded(before.receiver) == seed)
    #expect(before.inbox.capacity == 1 && before.outbox.capacity == capacity)
    #expect(before.inbox.pending.isEmpty && before.outbox.pending.isEmpty)
    #expect(before.offers.map(amount) == [1, 2])
    #expect(before.tickets == [nil, 0, 1, 2])
    #expect(try !root.isEnabled(deliver))
    let inputs = try root.actionCandidates()
    let posts = try root.successors()
    try #require(posts.count == 6)
    var accepted = 0
    for requested in 1...2 {
        let reserved = post(requested, 0)
        #expect(inputs.contains(reserved))
        #expect(try !root.isEnabled(reserved))
        #expect(!posts.contains { $0.action == reserved })
        for ticket: Int? in [nil, 1, 2] {
            let input = post(requested, ticket)
            #expect(try root.isEnabled(input))
            let matching = posts.filter { $0.action == input }
            try #require(matching.count == 1)
            let queued = try #require(matching.first?.machine)
            let posted = try room(queued._systemModelForStep())
            try #require(posted.inbox.pending.count == 1)
            let head = posted.inbox.pending[0]
            #expect(amount(head.input) == requested)
            #expect(head.ticket == ticket)
            #expect(posted.outbox.pending.isEmpty)
            #expect(encoded(posted.receiver) == seed)

            // Ticket.Wanted deliberately does not consult the generated plan.
            let expected = stock >= requested && (ticket == nil || capacity >= 2)
            let candidates = try queued.actionCandidates()
            #expect(candidates.contains(deliver))
            #expect(try queued.isEnabled(deliver) == expected)
            let edges = try queued.successors()
            record("machine", seed - stock, stock, capacity, requested, ticket, !edges.isEmpty)
            try #require(edges.count == (expected ? 1 : 0))
            guard expected else {
                let unchanged = try room(queued._systemModelForStep())
                let intact = unchanged.structuralIdentity == posted.structuralIdentity
                #expect(intact)
                continue
            }
            let edge = try #require(edges.first)
            #expect(edge.action == deliver)
            let next = try room(edge.machine._systemModelForStep())
            #expect(next.inbox.pending.isEmpty)
            #expect(encoded(next.receiver) == seed - requested)
            try #require(next.outbox.pending.count == (ticket == nil ? 1 : 2))
            guard case .event(let payload) = next.outbox.pending[0] else {
                Issue.record("Delivery omitted the first event")
                continue
            }
            #expect(event(payload) == requested)
            if let ticket {
                guard case .reply(let address, let result) = next.outbox.pending[1] else {
                    Issue.record("Delivery omitted the addressed reply after the event")
                    continue
                }
                #expect(address == ticket)
                #expect(reply(result) == stock - requested)
            }
            #expect(try !edge.machine.isEnabled(deliver))
            accepted += 1
        }
    }
    return accepted
}

private func requireSubmission(_ step: SwiftTLATesting.CheckReport.Step, amount: Int, ticket: Int?) throws {
    let move = try #require(step.turn?.events.moves.first)
    let address = ticket.map { String($0) } ?? "nil"
    #expect(move.kind == .parent)
    #expect(move.path == "self")
    #expect(move.action == "submit(amount: \(amount), ticket: \(address))")
    #expect(step.arguments == ["amount": String(amount), "ticket": address])
}

private func requireDelivery(_ step: SwiftTLATesting.CheckReport.Step, amount: Int) throws {
    let moves = try #require(step.turn?.events.moves)
    try #require(moves.count == 2)
    #expect(moves.map(\.kind) == [.member, .handler])
    #expect(moves.map(\.path) == ["room", "room"])
    #expect(moves.map(\.action) == ["deliver", "publish"])
    #expect(moves[0].output == nil)
    let event = try #require(moves[1].output)
    #expect(event.sender == "room.receiver")
    #expect(event.receiver == "room")
    #expect(event.effect == "notice")
    #expect(event.arguments == [.int(amount)])
}

@Test private func checkedTicketRelation() async throws {
    var published = 0
    var pending = 0
    for encoding in Offer.Encoding.allCases {
        for stock in 0...2 {
            for capacity in 1...3 {
                let report: SwiftTLATesting.CheckReport
                // Each #check runs in an isolated process and needs a closed configuration.
                switch (encoding, stock, capacity) {
                case (.primary, 0, 1):
                    report = try await #check(TicketTrial.self, configuration: .init(stock: 0, capacity: 1))
                case (.primary, 0, 2):
                    report = try await #check(TicketTrial.self, configuration: .init(stock: 0, capacity: 2))
                case (.primary, 0, 3):
                    report = try await #check(TicketTrial.self, configuration: .init(stock: 0, capacity: 3))
                case (.primary, 1, 1):
                    report = try await #check(TicketTrial.self, configuration: .init(stock: 1, capacity: 1))
                case (.primary, 1, 2):
                    report = try await #check(TicketTrial.self, configuration: .init(stock: 1, capacity: 2))
                case (.primary, 1, 3):
                    report = try await #check(TicketTrial.self, configuration: .init(stock: 1, capacity: 3))
                case (.primary, 2, 1):
                    report = try await #check(TicketTrial.self, configuration: .init(stock: 2, capacity: 1))
                case (.primary, 2, 2):
                    report = try await #check(TicketTrial.self, configuration: .init(stock: 2, capacity: 2))
                case (.primary, 2, 3):
                    report = try await #check(TicketTrial.self, configuration: .init(stock: 2, capacity: 3))
                case (.reserve, 0, 1):
                    report = try await #check(ReserveTicketTrial.self, configuration: .init(stock: 0, capacity: 1))
                case (.reserve, 0, 2):
                    report = try await #check(ReserveTicketTrial.self, configuration: .init(stock: 0, capacity: 2))
                case (.reserve, 0, 3):
                    report = try await #check(ReserveTicketTrial.self, configuration: .init(stock: 0, capacity: 3))
                case (.reserve, 1, 1):
                    report = try await #check(ReserveTicketTrial.self, configuration: .init(stock: 1, capacity: 1))
                case (.reserve, 1, 2):
                    report = try await #check(ReserveTicketTrial.self, configuration: .init(stock: 1, capacity: 2))
                case (.reserve, 1, 3):
                    report = try await #check(ReserveTicketTrial.self, configuration: .init(stock: 1, capacity: 3))
                case (.reserve, 2, 1):
                    report = try await #check(ReserveTicketTrial.self, configuration: .init(stock: 2, capacity: 1))
                case (.reserve, 2, 2):
                    report = try await #check(ReserveTicketTrial.self, configuration: .init(stock: 2, capacity: 2))
                case (.reserve, 2, 3):
                    report = try await #check(ReserveTicketTrial.self, configuration: .init(stock: 2, capacity: 3))
                default:
                    Issue.record("Missing ticket configuration")
                    return
                }
                #expect(report.outcome == .held)
                for invariant in ["startAndHead", "deliveryEnabled", "takesOnlyTheHead", "exactState"] {
                    #expect(report.claims[invariant] == .held)
                }
                let allowed = stock * (capacity == 1 ? 1 : 3)
                #expect(report.distinctStates == 7 + allowed)
                for amount in 1...2 {
                    for (suffix, slots) in [("None", 1), ("A", 2), ("B", 2)] {
                        let key = String(amount) + suffix
                        #expect(report.claims["posted" + key] == .reached)
                        let actual = try #require(report.claims["delivered" + key])
                        let posted = try #require(report.witnesses["posted" + key])
                        let ticket: Int? = suffix == "None" ? nil : (suffix == "A" ? 1 : 2)
                        try #require(posted.steps.count == 2)
                        try requireSubmission(posted.steps[1], amount: amount, ticket: ticket)
                        let path = report.witnesses["delivered" + key]
                        if actual == .reached {
                            let steps = try #require(path?.steps)
                            try #require(steps.count == 3)
                            try requireSubmission(steps[1], amount: amount, ticket: ticket)
                            try requireDelivery(steps[2], amount: amount)
                        } else {
                            #expect(path == nil)
                        }
                        record("check", encoding.rawValue, stock, capacity, amount, ticket, actual == .reached)
                        let expected = stock >= amount && capacity >= slots
                        #expect(actual == (expected ? .reached : .notReached))
                        if actual == .reached { published += 1 }
                        if actual == .notReached { pending += 1 }
                    }
                }
            }
        }
    }
    #expect(published == 42)
    #expect(pending == 66)
}

// The selected control names an independently rebuilt package. The model
// itself has no mode switch. A clean package fails each control.
@Test(.enabled(if: ProcessInfo.processInfo.environment["R3_CONTROL"] != nil))
private func changedTicketWitness() async throws {
    let variant = try #require(ProcessInfo.processInfo.environment["R3_CONTROL"])
    let capacity = try #require(["always": 1, "twice": 2, "misroute": 3][variant])
    let ticket: Int? = capacity == 1 ? nil : 1
    var trial = TicketTrial(stock: 2, capacity: capacity)
    try trial.submit(1, ticket: ticket)
    let before = trial.room.structuralIdentity
    let turn = try #require(trial.room._turnList.first { Stockroom._linkedName($0) == "deliver" })
    var room = trial.room
    let accepted = room._take(turn)
    let report: SwiftTLATesting.CheckReport
    let claim: String
    if capacity == 3 {
        try #require(accepted)
        #expect(room.receiver.encoded == 4)
        #expect(room.inbox.pending.isEmpty)
        try #require(room.outbox.pending.count == 2)
        guard case .event(.notice(1)) = room.outbox.pending[0],
              case .reply(ticket: 2, value: .take(1)) = room.outbox.pending[1] else {
            Issue.record("Expected an event followed by the misdirected reply to 2")
            return
        }
        claim = "exactState"
        report = try await #check(TicketTrial.self, configuration: .init(stock: 2, capacity: 3),
                                  claims: \.exactState, failing: \.exactState)
    } else {
        try #require(!accepted)
        #expect(room.structuralIdentity == before)
        #expect(room.inbox.pending.count == 1)
        #expect(room.outbox.pending.isEmpty)
        claim = "deliveryEnabled"
        if capacity == 1 {
            report = try await #check(TicketTrial.self, configuration: .init(stock: 2, capacity: 1),
                                      claims: \.deliveryEnabled, failing: \.deliveryEnabled)
        } else {
            report = try await #check(TicketTrial.self, configuration: .init(stock: 2, capacity: 2),
                                      claims: \.deliveryEnabled, failing: \.deliveryEnabled)
        }
    }
    try #require(report.outcome == .violated(claim))
    #expect(report.claims[claim] == .violated)
    let steps = try #require(report.trace?.steps)
    try #require(steps.count == (accepted ? 3 : 2))
    try requireSubmission(steps[1], amount: 1, ticket: ticket)
    if accepted {
        try requireDelivery(steps[2], amount: 1)
    }
    print("R3Control\t\(variant)\tSwift\t\(claim)\t\(steps.count)")
}
