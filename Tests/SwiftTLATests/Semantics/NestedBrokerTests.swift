@testable import CheckFixtures
import Foundation
@_spi(Checking) @testable import SwiftTLA
import Testing
import UpstreamParity

struct NestedBrokerTests {
    private typealias Broker = NestedBroker.Interleaving

    private var scenario: CheckRequest<Broker> {
        CheckRequest("NestedBroker", checking: [.validCall, .complete], deadlock: nil)
    }

    /// The second response arrives while the first caller has yet to
    /// drain its reply. Read the actual committed edges, including refusals
    /// by absence, and compare the saved calls against the typed models.
    @Test func delayedPublication() throws {
        let report = try scenario.checkReport(maximumStates: 20)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("\(report)")
            return
        }
        try #require(report.propertyResults[.validCall]?.observed == .satisfied)
        try #require(report.propertyResults[.complete]?.observed == .satisfied)
        // The single seed action adds one root and one edge to RefNested.
        try #require(graph.initialStates.count == 1 && graph.states.count == 15 && graph.edgeCount == 17)
        let edges = graph.transitions
        var state = try #require(graph.initialStates.first)
        func move(_ action: Broker.Action) throws -> NestedBroker {
            let matching = (edges[state] ?? []).filter { $0.action == action }
            try #require(matching.count == 1)
            state = matching[0].target
            return try Broker(snapshot: state)._systemModelForStep()
        }

        let callers = [1, 2].map { LeasePool.caller(path: [1], key: $0, lifetime: 1, process: 1, site: 1) }
        let broker = LeasePool.caller(path: [2], key: 1, lifetime: 1, process: 1, site: 1)
        var upstream = LeasePool(endpoint: 1, tickets: [1, 2], callers: callers)
        let first = try upstream.reserve(1, for: callers[0])
        let second = try upstream.reserve(2, for: callers[1])
        var downstream = LeasePool(endpoint: 2, tickets: [11, 12], callers: [broker])
        var frames = Continuations<Int>(capacity: 1)
        var replies = SwiftTLA.Mailbox<Continuations<Int>.Completion>(capacity: 1)
        let start = try move(._inside_self(.seed))
        #expect(start.inbox.pending == [1, 2])

        for call in [first, second] {
            let ticket = call.address.ticket
            let forwarded = try move(._inside_self(.forward))
            let request = try #require(forwarded.worker.inbox.pending.first)
            let inner = try #require(request.ticket)
            try #require(inner == ticket + 10)
            let service = try downstream.reserve(inner, for: broker)
            try frames.suspend(call, awaiting: service)
            #expect(forwarded.pending == frames.waiting[0].upstream.address.ticket)
            #expect(forwarded.inbox.pending == (ticket == 1 ? [2] : []))
            #expect(!(edges[state] ?? []).contains { $0.action == ._inside_self(.forward) })

            let delivered = try move(._inside_worker(._inside_self(.deliver)))
            guard case .reply(let address, .increment(let answer)) = try #require(delivered.worker.outbox.pending.first) else {
                Issue.record("The worker owes a directed reply")
                return
            }
            try #require(address == service.address.ticket && answer == ticket + 7)
            let ready = try move(._inside_self(.receive))
            frames.receive(service, value: answer)
            #expect(try downstream.consume(endpoint: 2, ticket: address, caller: broker) == .resume)
            #expect(ready.pending == frames.ready[0].request.address.ticket && ready.value == frames.ready[0].value)
            #expect(ready.worker.inbox.pending.isEmpty && ready.worker.outbox.pending.isEmpty)

            if ticket == 2 {
                try #require(!replies.hasRoom(for: 1))
                #expect(ready.outbox.pending == [1] && ready.published == 8)
                #expect((edges[state] ?? []).map(\.action) == [._inside_self(.accept)])
                let consumed = try move(._inside_self(.accept))
                let head = try replies.current()
                #expect(head.request == first && head.value == 8)
                replies.removeFirst()
                #expect(try upstream.consume(endpoint: 1, ticket: 1, caller: head.request.caller) == .resume)
                #expect(consumed.pending == 2 && consumed.value == 9)
                #expect(consumed.tickets == [1] && consumed.answers == [8])
            }
            try #require(replies.hasRoom(for: 1))
            replies.append(try frames.resume(call))
            let sent = try move(._inside_self(.publish))
            let actual = try replies.current()
            #expect(sent.outbox.pending == [actual.request.address.ticket] && sent.published == actual.value)
            #expect(sent.inbox.pending == forwarded.inbox.pending)
            #expect(sent.pending == 0 && sent.value == 0)
        }

        let done = try move(._inside_self(.accept))
        let last = try replies.current()
        #expect(last.request == second && last.value == 9)
        replies.removeFirst()
        #expect(try upstream.consume(endpoint: 1, ticket: 2, caller: last.request.caller) == .resume)
        #expect(upstream.outstanding.isEmpty && downstream.outstanding.isEmpty)
        #expect(done.tickets == [1, 2] && done.answers == [8, 9])
        #expect(done.outbox.pending.isEmpty && done.inbox.pending.isEmpty)
        #expect((edges[state] ?? []).isEmpty)
    }

    @Test(.enabled(if: pinnedTLCIsInstalled))
    func completeGraph() throws {
        let fixture = try checkedScenario(scenario, in: "../CheckFixtures/NestedBroker.swift",
                                          importing: ["../CheckFixtures/DeliveryRoom.swift"])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (report, _) = try expectCompleteConfiguredTLCMatch(scenario: scenario, caseID: "nested-broker",
            rendered: fixture, maximumStates: 20, in: directory)
        #expect(report.states == 15)
    }
}
