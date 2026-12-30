@testable import DoorClient
import Foundation
import RelayKit
import SwiftTLA
import SwiftTLATesting
import Testing

// Isolate a bad proposal from other violating starts in the same graph.
// Each package contains the same guarded copy of the complete authored roots.
fileprivate struct TicketRow: Sendable, Codable {
    let code: Int
    let stock: Int
    let capacity: Int
    let proposal: Int

    static let rows = [3, 7].flatMap { code in
        (0...2).flatMap { stock in
            (1...3).flatMap { capacity in
                (1...6).map { TicketRow(code: code, stock: stock, capacity: capacity, proposal: $0) }
            }
        }
    }
}

@Suite(.serialized)
struct TicketRowTests {
    @Test(arguments: TicketRow.rows)
    fileprivate func isolated(_ row: TicketRow) async throws {
        let version = try #require(ProcessInfo.processInfo.environment["R3_MATRIX"])
        try #require(["clean", "always", "twice", "misroute"].contains(version))
        let stock = row.stock
        let capacity = row.capacity
        let proposal = row.proposal
        let amount = (proposal - 1) / 3 + 1
        let ticket = (proposal - 1) % 3
        let suffix = ["None", "A", "B"][ticket]
        let key = String(amount) + suffix
        let legal = stock >= amount && (ticket == 0 || capacity >= 2)
        let suppressed = legal && ((version == "always" && ticket == 0 && capacity == 1)
            || (version == "twice" && ticket != 0 && capacity == 2))
        let misdirected = legal && version == "misroute" && ticket != 0

        // Collect the graph before asking a safety question. A finding on the
        // submit edge must not mask whether the delivery edge exists.
        let address: Int? = ticket == 0 ? nil : ticket
        let destination = address.map { misdirected ? $0 + 1 : $0 }
        let directResult: (delivered: Bool, destination: Int?)
        let graph: SwiftTLATesting.CheckReport
        let safety: SwiftTLATesting.CheckReport
        let claim = misdirected ? "exactState" : "deliveryEnabled"
        if row.code == 3 {
            var trial = ScopedTicketTrial(stock: stock, capacity: capacity, proposal: proposal)
            try trial.submit(amount, ticket: address)
            directResult = try direct(trial.room, amount: amount, ticket: address, stock: stock,
                   accepted: legal && !suppressed, destination: destination, stock: { $0.encoded - 3 },
                   requested: { switch $0 { case .take(let n): n } },
                   event: { switch $0 { case .notice(let n): n } },
                   reply: { switch $0 { case .take(let n): n } })
            graph = try await #check(ScopedTicketTrial.self, configuration: .init(stock: row.stock, capacity: row.capacity, proposal: row.proposal),
                claims: \.posted1None, \.posted1A, \.posted1B,
                \.posted2None, \.posted2A, \.posted2B,
                \.delivered1None, \.delivered1A, \.delivered1B,
                \.delivered2None, \.delivered2A, \.delivered2B)
            if suppressed {
                safety = try await #check(ScopedTicketTrial.self, configuration: .init(stock: row.stock, capacity: row.capacity, proposal: row.proposal),
                    claims: \.deliveryEnabled, failing: \.deliveryEnabled)
            } else if misdirected {
                safety = try await #check(ScopedTicketTrial.self, configuration: .init(stock: row.stock, capacity: row.capacity, proposal: row.proposal),
                    claims: \.exactState, failing: \.exactState)
            } else {
                safety = try await #check(ScopedTicketTrial.self, configuration: .init(stock: row.stock, capacity: row.capacity, proposal: row.proposal),
                    claims: \.startAndHead, \.deliveryEnabled, \.takesOnlyTheHead, \.exactState)
            }
        } else {
            var trial = ScopedReserveTicketTrial(stock: stock, capacity: capacity, proposal: proposal)
            try trial.submit(amount, ticket: address)
            directResult = try direct(trial.room, amount: amount, ticket: address, stock: stock,
                   accepted: legal && !suppressed, destination: destination, stock: { $0.encoded - 7 },
                   requested: { switch $0 { case .take(let n): n } },
                   event: { switch $0 { case .notice(let n): n } },
                   reply: { switch $0 { case .take(let n): n } })
            graph = try await #check(ScopedReserveTicketTrial.self, configuration: .init(stock: row.stock, capacity: row.capacity, proposal: row.proposal),
                claims: \.posted1None, \.posted1A, \.posted1B,
                \.posted2None, \.posted2A, \.posted2B,
                \.delivered1None, \.delivered1A, \.delivered1B,
                \.delivered2None, \.delivered2A, \.delivered2B)
            if suppressed {
                safety = try await #check(ScopedReserveTicketTrial.self, configuration: .init(stock: row.stock, capacity: row.capacity, proposal: row.proposal),
                    claims: \.deliveryEnabled, failing: \.deliveryEnabled)
            } else if misdirected {
                safety = try await #check(ScopedReserveTicketTrial.self, configuration: .init(stock: row.stock, capacity: row.capacity, proposal: row.proposal),
                    claims: \.exactState, failing: \.exactState)
            } else {
                safety = try await #check(ScopedReserveTicketTrial.self, configuration: .init(stock: row.stock, capacity: row.capacity, proposal: row.proposal),
                    claims: \.startAndHead, \.deliveryEnabled, \.takesOnlyTheHead, \.exactState)
            }
        }
        let deliveredDirectly = directResult.delivered
        try #require(graph.outcome == .held)
        let posts = graph.claims.filter { $0.key.hasPrefix("posted") && $0.value == .reached }
        try #require(posts.count == 1 && posts["posted" + key] == .reached)
        let posted = try #require(graph.witnesses["posted" + key])
        try #require(posted.steps.count == 2)
        try requireSubmission(posted.steps[1], amount: amount, ticket: address)
        let goal = try #require(graph.claims["delivered" + key])
        try #require(goal == .reached || goal == .notReached)
        let delivered = goal == .reached
        #expect(deliveredDirectly == delivered)
        try #require(graph.distinctStates == (delivered ? 3 : 2))
        if delivered {
            let path = try #require(graph.witnesses["delivered" + key])
            try #require(path.steps.count == 3)
            try requireSubmission(path.steps[1], amount: amount, ticket: address)
            try requireDelivery(path.steps[2], amount: amount)
        } else {
            #expect(graph.witnesses["delivered" + key] == nil)
        }
        #expect(delivered == (legal && !suppressed))
        var result = "held"
        if suppressed || misdirected {
            try #require(safety.outcome == .violated(claim))
            try #require(safety.claims[claim] == .violated)
            let steps = try #require(safety.trace?.steps)
            try #require(steps.count == (misdirected ? 3 : 2))
            try requireSubmission(steps[1], amount: amount, ticket: address)
            if misdirected {
                try requireDelivery(steps[2], amount: amount)
            }
            result = claim
        } else {
            try #require(safety.outcome == .held)
            try #require(safety.distinctStates == graph.distinctStates)
            for name in ["startAndHead", "deliveryEnabled", "takesOnlyTheHead", "exactState"] {
                #expect(safety.claims[name] == .held)
            }
        }
        let observed = deliveredDirectly ? "reached" : "notReached"
        let wrongAddress = deliveredDirectly && directResult.destination != address
        let directVerdict = deliveredDirectly != legal ? "deliveryEnabled" : (wrongAddress ? "exactState" : "held")
        print("R3Row\t\(version)\tdirect\t\(row.code)\t\(stock)\t\(capacity)\t\(proposal)\t\(observed)\t\(directVerdict)")
        let observedGoal = delivered ? "reached" : "notReached"
        print("R3Row\t\(version)\tcheck\t\(row.code)\t\(stock)\t\(capacity)\t\(proposal)\t\(observedGoal)\t\(result)")
    }
}

private func direct<M: SwiftTLA.Model>(
    _ initial: Courier<M>, amount: Int, ticket: Int?, stock start: Int,
    accepted: Bool, destination: Int?,
    stock: (M) -> Int, requested: (M.Input) -> Int,
    event: (M.Output) -> Int, reply: (M.Reply) -> Int
) throws -> (delivered: Bool, destination: Int?) where Courier<M>: _LinkedComposable & _HeldFields {
    var room = initial
    let turn = try #require(room._turnList.first { Courier<M>._linkedName($0) == "deliver" })
    try #require(room.inbox.pending.count == 1)
    #expect(requested(room.inbox.pending[0].input) == amount)
    #expect(room.inbox.pending[0].ticket == ticket)
    #expect(room.outbox.pending.isEmpty)
    #expect(stock(room.receiver) == start)
    let before = room.structuralIdentity
    let delivered = room._take(turn)
    try #require(delivered == accepted)
    if !delivered {
        let intact = room.structuralIdentity == before
        #expect(intact)
        return (false, nil)
    }
    #expect(room.inbox.pending.isEmpty)
    #expect(stock(room.receiver) == start - amount)
    try #require(room.outbox.pending.count == (ticket == nil ? 1 : 2))
    if case .event(let value) = room.outbox.pending[0] {
        #expect(event(value) == amount)
    } else {
        Issue.record("Missing event")
    }
    if let destination {
        if case .reply(let address, let value) = room.outbox.pending[1] {
            #expect(address == destination)
            #expect(reply(value) == start - amount)
            return (true, address)
        } else {
            Issue.record("Missing reply")
        }
    }
    return (true, nil)
}
