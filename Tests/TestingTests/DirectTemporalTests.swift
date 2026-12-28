@testable import CheckFixtures
import SwiftTLATesting
import Testing

struct DirectTemporalTests {
    @Test("An empty conjunction holds only after the search finishes")
    func emptyConjunction() async throws {
        let complete = try await #check(DirectTemporalProgress.self, claims: \.empty)
        #expect(complete.outcome == .held)
        #expect(complete.claims == ["empty": .held])
        #expect(complete.distinctStates == 3)
        #expect(complete.trace == nil)

        var capped: CheckReport?
        try await withKnownIssue {
            capped = try await #check(DirectTemporalProgress.self, claims: \.empty, maximumStates: 2)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("DirectTemporalProgress did not finish: the search reached its limit of 2 states") }
        }
        let incomplete = try #require(capped)
        #expect(incomplete.outcome == .stateLimitReached)
        #expect(incomplete.claims == ["empty": .undetermined])
        #expect(incomplete.trace == nil)
    }

    @Test("The initial state selects the nested conjunction and keeps its always clause under fairness")
    func scopedConjunction() async throws {
        let skipped = try await #check(DirectTemporalProgress.self, claims: \.skipped)
        #expect(skipped.outcome == .held)
        #expect(skipped.claims == ["skipped": .held])
        let selected = try await #check(DirectTemporalProgress.self, claims: \.selected, failing: \.selected)
        try expectFairFailure(selected, "selected")
    }

    @Test("A finite claim sees the root and a newly admitted successor, even without a second arrival")
    func firstVisit() async throws {
        let start = try await #check(DirectTemporalProgress.self, claims: \.falseAtStart, failing: \.falseAtStart)
        #expect(start.outcome == .violated("falseAtStart"))
        #expect(start.trace?.steps.map { $0.state["phase"] } == ["0"])
        let move = try await #check(DirectTemporalProgress.self, claims: \.finiteOnly, failing: \.finiteOnly)
        #expect(move.outcome == .violated("finiteOnly"))
        #expect(move.trace?.steps.map { $0.state["phase"] } == ["0", "1"])
    }

    @Test("An alwaysStep violation on a new successor names the edge that first reached it")
    func firstMove() async throws {
        let report = try await #check(DirectTemporalProgress.self, claims: \.firstMove, failing: \.firstMove)
        #expect(report.outcome == .violated("firstMove"))
        #expect(report.claims == ["firstMove": .violated])
        let trace = try #require(report.trace)
        #expect(trace.cycleStart == nil)
        #expect(trace.steps.map { $0.state["phase"] } == ["0", "1"])
        #expect(trace.steps.map(\.action) == [nil, "advance"])
    }

    @Test("A later edge into an already reached node keeps its own source and action")
    func lateMove() async throws {
        let goal = try await #check(DirectTemporalDiamond.self, claims: \.joined)
        #expect(goal.outcome == .held)
        #expect(goal.claims == ["joined": .reached])
        let first = try #require(goal.witnesses["joined"])
        #expect(first.steps.map { $0.state["node"] } == ["0", "1", "3"])
        #expect(first.steps.map(\.action) == [nil, "left", "joinLeft"])

        let report = try await #check(DirectTemporalDiamond.self, claims: \.rejectRightJoin, failing: \.rejectRightJoin)
        #expect(report.outcome == .violated("rejectRightJoin"))
        #expect(report.claims == ["rejectRightJoin": .violated])
        let later = try #require(report.trace)
        #expect(later.cycleStart == nil)
        #expect(later.steps.map { $0.state["node"] } == ["0", "2", "3"])
        #expect(later.steps.map(\.action) == [nil, "right", "joinRight"])
        #expect(first.steps.last?.state == later.steps.last?.state)
    }

    @Test("A bad second arrival precedes a later fifth vertex")
    func joinedBeforeLimit() async throws {
        let report = try await #check(DirectTemporalDiamond.self, claims: \.rejectRightJoin,
                                      failing: \.rejectRightJoin, maximumStates: 4)
        #expect(report.outcome == .violated("rejectRightJoin"))
        let trace = try #require(report.trace)
        #expect(trace.cycleStart == nil)
        #expect(trace.steps.map { $0.state["node"] } == ["0", "2", "3"])
        #expect(trace.steps.map(\.action) == [nil, "right", "joinRight"])
    }

    @Test("Declaration order selects a finite prefix or a fair lasso when both clauses fail")
    func firstFailingClause() async throws {
        let safety = try await #check(DirectTemporalProgress.self, claims: \.safetyFirst, failing: \.safetyFirst)
        #expect(safety.outcome == .violated("safetyFirst"))
        #expect(safety.claims == ["safetyFirst": .violated])
        let trace = try #require(safety.trace)
        #expect(trace.cycleStart == nil)
        #expect(trace.steps.map { $0.state["phase"] } == ["0", "1"])
        #expect(trace.steps.map(\.action) == [nil, "advance"])

        let progress = try await #check(DirectTemporalProgress.self, claims: \.progressFirst, failing: \.progressFirst)
        try expectFairFailure(progress, "progressFirst")
    }

    private func expectFairFailure(_ report: CheckReport, _ name: String) throws {
        #expect(report.outcome == .violated(name))
        #expect(report.claims == [name: .violated])
        let trace = try #require(report.trace)
        #expect(trace.cycleStart == 2)
        #expect(trace.steps.map { $0.state["phase"] } == ["0", "1", "2", "2"])
        #expect(trace.steps.map(\.action) == [nil, "advance", "advance", nil])
    }
}
