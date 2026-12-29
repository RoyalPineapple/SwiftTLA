@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import SwiftTLADelivery
import SwiftTLATesting
import Testing

/// Packet 7, Lowering.tla. Check Wanted at every physical source in the
/// production graph. The labels come from the operation, never from a delta
/// inferred by comparing the two endpoints.
struct LoweringTests {
    private struct Answer: Hashable {
        let ticket: Int
        let granted: Int
    }

    private struct Desk: Hashable {
        var stock = 1
        var requests: [Int] = []
        var replies: [Answer] = []

        init() {}

        init(_ value: StockDriver, capacity: Int) throws {
            try #require(value.inbox.capacity == capacity && value.outbox.capacity == 1)
            stock = value.receiver.stock
            for request in value.inbox.pending {
                guard case .take = request.input else {
                    Issue.record("Unexpected command")
                    continue
                }
                requests.append(try #require(request.ticket))
            }
            for publication in value.outbox.pending {
                guard case .reply(let ticket, .take(let granted)) = publication else {
                    Issue.record("The quiet operation published an event")
                    continue
                }
                replies.append(Answer(ticket: ticket, granted: granted))
            }
        }
    }

    private struct Row: Hashable {
        var clients: [Int]
        var desks: [Desk]

        // SendSpec, ServeSpec and DrainSpec. Neither aliasing nor available
        // reply room is inferred from which moves happened to succeed.
        func wanted(shared: Bool, capacity: Int) -> [Int: Row] {
            var result: [Int: Row] = [:]
            for i in clients.indices where clients[i] == 0 {
                let k = shared ? 0 : i
                if desks[k].requests.count < capacity {
                    var next = self
                    next.clients[i] = 1
                    next.desks[k].requests.append(i + 1)
                    result[i + 1] = next
                }
            }
            for (k, desk) in desks.enumerated() {
                if let head = desk.requests.first, desk.replies.isEmpty {
                    var next = self
                    next.desks[k].stock = 0
                    next.desks[k].requests.removeFirst()
                    next.desks[k].replies = [Answer(ticket: head, granted: desk.stock)]
                    result[k + 3] = next
                }
                if let head = desk.replies.first {
                    var next = self
                    next.desks[k].replies.removeFirst()
                    next.clients[head.ticket - 1] = 2 + head.granted
                    result[k + 5] = next
                }
            }
            return result
        }
    }

    private func compare<Spec: SystemSpecification>(
        _ machine: SystemMachine<Spec>.Type, configuration: Spec.Configuration,
        shared: Bool, capacity: Int, completion: SystemMachine<Spec>.Property?,
        labels: [SystemMachine<Spec>.Action: Int],
        read: (Spec.Model) throws -> Row
    ) throws where SystemMachine<Spec>.Property: CaseIterable {
        typealias M = SystemMachine<Spec>
        let report = try CheckRequest<M>("Lowering", checking: Set(M.Property.allCases), deadlock: nil,
            starts: { _ in try M.initialMachines(configuration: configuration) }).checkReport(maximumStates: 100)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("\(report)")
            return
        }
        if let completion {
            try #require(report.propertyResults[completion]?.observed == .satisfied)
        }
        let external = completion == nil
        let count = external ? 15 : (shared ? (capacity == 1 ? 15 : 17) : 16)
        try #require(graph.states.count == count)
        try #require(graph.initialStates.count == 1)
        let initial = try #require(graph.initialStates.first)
        let expected = Row(clients: [0, 0], desks: Array(repeating: Desk(), count: shared ? 1 : 2))
        #expect(try read(M(snapshot: initial)._systemModelForStep()) == expected)
        var distinct = Set<Row>()
        var finals = Set<[Int]>()
        let transitions = graph.transitions
        for source in graph.states {
            let from = try read(M(snapshot: source)._systemModelForStep())
            distinct.insert(from)
            try #require(from.desks.flatMap(\.replies).allSatisfy { (1...2).contains($0.ticket) })
            var wanted = from.wanted(shared: shared, capacity: capacity)
            // Only the open model gives moving owned turns priority over external requests.
            if external && (wanted[3] != nil || wanted[4] != nil) {
                wanted = wanted.filter { $0.key == 3 || $0.key == 4 }
            }
            var seen: [Int: Row] = [:]
            for edge in transitions[source] ?? [] {
                let symbol = try #require(labels[edge.action])
                let target = try read(M(snapshot: edge.target)._systemModelForStep())
                #expect(seen.updateValue(target, forKey: symbol) == nil)
            }
            #expect(seen == wanted, "at \(from)")
            #expect(seen.isEmpty == from.clients.allSatisfy { $0 >= 2 })
            if seen.isEmpty { finals.insert(from.clients) }
        }
        #expect(distinct.count == count)
        let outcomes: Set<[Int]> = shared ? [[2, 3], [3, 2]] : [[3, 3]]
        #expect(finals == outcomes)
    }

    @Test(arguments: [1, 2])
    func onePhysicalFIFO(_ capacity: Int) throws {
        try compare(SharedClients.Machine.self, configuration: .init(capacity: capacity),
            shared: true, capacity: capacity, completion: .completed, labels: [
                ._inside_self(.postFirst): 1, ._inside_self(.postSecond): 2, ._inside_system(._inside_desk(._inside_self(.deliver))): 3, ._inside_self(.accept): 5
            ]) { model in
                Row(clients: [model.system.first, model.system.second], desks: [try Desk(model.system.desk, capacity: capacity)])
            }
    }

    @Test(arguments: [1, 2])
    func twoIndependentFIFOs(_ capacity: Int) throws {
        try compare(SeparateClients.Machine.self, configuration: .init(capacity: capacity),
            shared: false, capacity: capacity, completion: .completed, labels: [
                ._inside_self(.postFirst): 1, ._inside_self(.postSecond): 2, ._inside_system(._inside_left(._inside_self(.deliver))): 3,
                ._inside_system(._inside_right(._inside_self(.deliver))): 4, ._inside_self(.acceptLeft): 5, ._inside_self(.acceptRight): 6
            ]) { model in
                Row(clients: [model.system.first, model.system.second],
                    desks: try [model.system.left, model.system.right].map { try Desk($0, capacity: capacity) })
            }
    }

    @Test(arguments: [1, 2])
    func externalSharedRequests(_ capacity: Int) throws {
        try compare(SharedDesk.Machine.self, configuration: .init(capacity: capacity),
            shared: true, capacity: capacity, completion: nil, labels: [
                .postFirst: 1, .postSecond: 2, ._inside_desk(._inside_self(.deliver)): 3, .accept: 5
            ]) { model in
                Row(clients: [model.first, model.second], desks: [try Desk(model.desk, capacity: capacity)])
            }
    }

    @Test(arguments: [1, 2])
    func externalSeparateRequests(_ capacity: Int) throws {
        try compare(SeparateDesks.Machine.self, configuration: .init(capacity: capacity),
            shared: false, capacity: capacity, completion: nil, labels: [
                .postFirst: 1, .postSecond: 2, ._inside_left(._inside_self(.deliver)): 3,
                ._inside_right(._inside_self(.deliver)): 4, .acceptLeft: 5, .acceptRight: 6
            ]) { model in
                Row(clients: [model.first, model.second],
                    desks: try [model.left, model.right].map { try Desk($0, capacity: capacity) })
            }
    }

    @Test(arguments: [1, 2])
    func publicClaims(_ capacity: Int) async throws {
        // Swift Testing runs each check in a child that cannot capture the test argument.
        let shared: SwiftTLATesting.CheckReport
        let split: SwiftTLATesting.CheckReport
        switch capacity {
        case 1:
            shared = try await #check(SharedDesk.self, configuration: .init(capacity: 1))
            split = try await #check(SeparateDesks.self, configuration: .init(capacity: 1))
        case 2:
            shared = try await #check(SharedDesk.self, configuration: .init(capacity: 2))
            split = try await #check(SeparateDesks.self, configuration: .init(capacity: 2))
        default:
            Issue.record("Unexpected capacity \(capacity)")
            return
        }
        #expect(shared.claims["oneWinner"] == .held)
        #expect(shared.claims["firstWins"] == .reached)
        #expect(shared.claims["secondWins"] == .reached)
        #expect(split.claims["noDenials"] == .held)
        #expect(split.claims["bothWin"] == .reached)
    }
}
