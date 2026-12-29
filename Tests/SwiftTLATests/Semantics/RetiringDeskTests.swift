@testable import CheckFixtures
import Foundation
@_spi(Checking) @testable import SwiftTLA
import SwiftTLATesting
import Testing
import UpstreamParity

struct RetiringDeskTests {
    private typealias Desk = RetiringDesk.Interleaving

    @Test func publicRetirement() async throws {
        let report = try await #check(RetiringDesk.self)
        #expect(report.claims["accounted"] == .held)
        #expect(report.claims["noOverlap"] == .held)
        #expect(report.claims["servedByReplacement"] == .held)
        #expect(report.distinctStates == 32)
        #expect(report.transitions == 45)
    }

    /// RefRetire with Begin, FinishWork and CompleteCall collapsed into one
    /// atomic Driver delivery. Inspect every physical row, including those
    /// closing with two requests or with both answers still undelivered.
    @Test func replacementRequiresBothQueuesDrained() throws {
        let starts = try Desk.initialMachines()
        try #require(starts.count == 1)
        let start = try #require(starts.first)
        let report = try start.checkReport(properties: [], checkDeadlock: false, maximumStates: 32)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Expected complete retirement graph, got \(report)")
            return
        }
        try #require(graph.initialStates == [start.snapshot])
        let transitions = graph.transitions
        var waiting = Set<[Int]>()
        var finished = Set<Int>()
        for source in graph.states {
            let at = try Desk(snapshot: source)._systemModelForStep()
            let old = at.original
            let new = at.standby
            let sent = at.sent
            let called = old.receiver.calls
            let got = at.received
            try #require(0 <= got && got <= called && called <= sent && sent <= 2)
            let pending = old.inbox.pending.map(\.ticket)
            #expect(pending == (called..<sent).map { Optional($0 + 1) })
            let replies = old.outbox.pending.compactMap { item -> Int? in
                guard case .reply(let ticket, .identify(1)) = item else { return nil }
                return ticket
            }
            #expect(replies.count == old.outbox.pending.count)
            #expect(replies == (got..<called).map { $0 + 1 })
            var wanted = Set<Desk.Action>()
            if at.replaced {
                try #require(old.reusable && got == sent)
                if !at.reused {
                    wanted.insert(._inside_self(.sendRequest))
                } else if new.receiver.calls == 0 {
                    wanted.insert(._inside_standby(._inside_self(.deliver)))
                } else if at.answer == 0 {
                    wanted.insert(._inside_self(.consume))
                } else {
                    #expect(new.receiver.calls == 1 && at.answer == 2)
                    #expect(new.inbox.pending.isEmpty && new.outbox.pending.isEmpty)
                    wanted.insert(.stop)
                    finished.insert(sent)
                }
            } else {
                #expect(!at.reused && at.answer == 0 && new.receiver.calls == 0)
                #expect(new.inbox.pending.isEmpty && new.outbox.pending.isEmpty)
                if !old.closed {
                    wanted.insert(._inside_self(.retire))
                    if sent < 2 { wanted.insert(._inside_self(.sendRequest)) }
                } else if got == sent {
                    wanted.insert(._inside_self(.replace))
                } else if sent == 2 {
                    waiting.insert([sent - called, called - got])
                }
                if called < sent { wanted.insert(._inside_original(._inside_self(.deliver))) }
                if got < called { wanted.insert(._inside_self(.consume)) }
            }
            let actual = (transitions[source] ?? []).map(\.action)
            #expect(actual.count == wanted.count && Set(actual) == wanted)
        }
        #expect(waiting == [[2, 0], [1, 1], [1, 0], [0, 2], [0, 1]])
        #expect(finished == [0, 1, 2])
    }

    @Test(.enabled(if: pinnedTLCIsInstalled))
    func completeGraph() throws {
        let scenario = CheckRequest<Desk>("RetiringDesk", checking: [.accounted, .noOverlap, .servedByReplacement], deadlock: nil)
        let fixture = try checkedScenario(scenario, in: "../CheckFixtures/RetiringDeskFixtures.swift")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (report, _) = try expectCompleteConfiguredTLCMatch(scenario: scenario, caseID: "retiring-desk",
            rendered: fixture, maximumStates: 32, in: directory)
        #expect(report.states == 32)
    }
}
