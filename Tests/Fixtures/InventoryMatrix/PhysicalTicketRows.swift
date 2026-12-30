@testable import DoorClient
import Foundation
import RelayKit
import SwiftTLA
import Testing

// Use the original unscoped holder and the real generated Action. The row
// ends at the first opportunity to deliver the one accepted request.
@Test private func physicalTicketRows() throws {
    let version = try #require(ProcessInfo.processInfo.environment["R3_MATRIX"])
    let totals = ["clean": 42, "always": 36, "twice": 30, "misroute": 42]
    let expectedTotal = try #require(totals[version])
    var starts = 0
    var offered = 0
    var delivered = 0
    for code in [3, 7] {
        for stock in 0...2 {
            for capacity in 1...3 {
                let initial = code + stock
                let accepted: Int
                if code == 3 {
                    let machines = try _CheckedSubject<Stockroom>.initialMachines(configuration: .init(
                        offers: [.take(amount: 1), .take(amount: 2)], tickets: [nil, 0, 1, 2],
                        receiver: .init(initial: initial), inbox: .init(capacity: 1), outbox: .init(capacity: capacity)))
                    accepted = try physicalEdges(machines, version: version, seed: initial, stock: stock, capacity: capacity,
                        room: { $0 }, encoded: { $0.encoded }, post: { .post(input: .take(amount: $0), ticket: $1) },
                        deliver: ._inside_self(.deliver),
                        amount: { switch $0 { case .take(let n): n } },
                        event: { switch $0 { case .notice(let n): n } },
                        reply: { switch $0 { case .take(let n): n } })
                } else {
                    let machines = try _CheckedSubject<ReserveRoom>.initialMachines(configuration: .init(
                        offers: [.take(amount: 1), .take(amount: 2)], tickets: [nil, 0, 1, 2],
                        receiver: .init(initial: initial), inbox: .init(capacity: 1), outbox: .init(capacity: capacity)))
                    accepted = try physicalEdges(machines, version: version, seed: initial, stock: stock, capacity: capacity,
                        room: { $0 }, encoded: { $0.encoded }, post: { .post(input: .take(amount: $0), ticket: $1) },
                        deliver: ._inside_self(.deliver),
                        amount: { switch $0 { case .take(let n): n } },
                        event: { switch $0 { case .notice(let n): n } },
                        reply: { switch $0 { case .take(let n): n } })
                }
                let ordinary = stock * (capacity == 1 ? 1 : 3)
                let lost = version == "always" && capacity == 1 ? stock
                    : version == "twice" && capacity == 2 ? 2 * stock : 0
                #expect(accepted == ordinary - lost)
                starts += 1
                offered += 6
                delivered += accepted
            }
        }
    }
    #expect(starts == 18)
    #expect(offered == 108)
    #expect(delivered == expectedTotal)
    #expect(offered - delivered == 108 - expectedTotal)
}

private func physicalEdges<S: SystemSpecification, M: SwiftTLA.Model>(
    _ starts: [SystemSnapshot<S>], version: String, seed: Int, stock: Int, capacity: Int, room: (S.Model) -> Courier<M>,
    encoded: (M) -> Int, post: (Int, Int?) -> S.Action, deliver: S.Action,
    amount: (M.Input) -> Int, event: (M.Output) -> Int, reply: (M.Reply) -> Int
) throws -> Int where Courier<M>: _HeldFields {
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
            #expect(inputs.contains(input))
            #expect(try root.isEnabled(input))
            let matching = posts.filter { $0.action == input }
            try #require(matching.count == 1)
            let queued = try #require(matching.first?.machine)
            let posted = try room(queued._systemModelForStep())
            try #require(posted.inbox.pending.count == 1)
            #expect(posted.inbox.capacity == 1 && posted.outbox.capacity == capacity)
            let head = posted.inbox.pending[0]
            #expect(amount(head.input) == requested)
            #expect(head.ticket == ticket)
            #expect(posted.outbox.pending.isEmpty)
            #expect(encoded(posted.receiver) == seed)

            // The authored contract admits one event and, for an address, one reply.
            // Compare that to the actual edge and actual destination before classifying a finding.
            let legal = stock >= requested && (ticket == nil || capacity >= 2)
            let suppressed = legal && ((version == "always" && ticket == nil && capacity == 1)
                || (version == "twice" && ticket != nil && capacity == 2))
            let expected = legal && !suppressed
            let candidates = try queued.actionCandidates()
            #expect(candidates.contains(deliver))
            #expect(try queued.isEnabled(deliver) == expected)
            let edges = try queued.successors()
            try #require(edges.count == (expected ? 1 : 0))
            let delivered = !edges.isEmpty
            var verdict = delivered == legal ? "held" : "deliveryEnabled"
            if !delivered {
                let unchanged = try room(queued._systemModelForStep())
                let intact = unchanged.structuralIdentity == posted.structuralIdentity
                #expect(intact)
            } else {
                let edge = try #require(edges.first)
                #expect(edge.action == deliver)
                let next = try room(edge.machine._systemModelForStep())
                #expect(next.inbox.capacity == 1 && next.outbox.capacity == capacity)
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
                    #expect(address == (version == "misroute" ? ticket + 1 : ticket))
                    #expect(reply(result) == stock - requested)
                    if address != ticket { verdict = "exactState" }
                }
                #expect(try !edge.machine.isEnabled(deliver))
                accepted += 1
            }
            let proposal = (requested - 1) * 3 + (ticket ?? 0) + 1
            let status = delivered ? "reached" : "notReached"
            print("R3Row\t\(version)\tmachine\t\(seed - stock)\t\(stock)\t\(capacity)\t\(proposal)\t\(status)\t\(verdict)")
        }
    }
    return accepted
}
