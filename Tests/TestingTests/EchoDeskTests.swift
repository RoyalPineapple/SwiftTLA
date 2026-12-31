@testable import CheckFixtures
import SwiftTLATesting
import Testing

struct EchoDeskTests {
    @Test func unrelatedActivityCannotDrainFullMailboxes() async throws {
        let report = try await #check(EchoForeverDesk.self, claims: \.roomReturns, failing: \.roomReturns)
        #expect(report.outcome == .violated("roomReturns"))
        #expect(report.claims == ["roomReturns": .violated])
        let trace = try #require(report.trace)
        let loop = try #require(trace.cycleStart)
        let cycle = trace.steps.dropFirst(loop + 1)
        try #require(!cycle.isEmpty)
        #expect(cycle.allSatisfy { $0.turn?.events.moves.first?.action == "tick" })
        #expect(trace.steps[loop].state == trace.steps.last?.state)

        let drained = try await #check(DrainedDesk.self, claims: \.roomReturns)
        #expect(drained.claims == ["roomReturns": .held])
        #expect(drained.outcome == .held)
    }
}
