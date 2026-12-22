import SwiftTLA
import SwiftTLATesting
import Testing

struct NativeReportClientTests {
    @Test("The phase view checks two representatives")
    func viewedHistory() async throws {
        let report = try await #check(ViewedHistoryReport.self, claims: \.historyBelowTwo, view: \.phaseIdentity,
                                      maximumStates: 3)
        #expect(report.outcome == .held)
        #expect(report.claims == ["historyBelowTwo": .held])
        #expect(report.distinctStates == 2)
    }

    @Test("A violation the view still reaches is found at the second representative")
    func viewedViolation() async throws {
        let report = try await #check(ViewedHistoryReport.self, claims: \.historyAtZero, failing: \.historyAtZero,
                                      view: \.phaseIdentity, maximumStates: 3)
        #expect(report.outcome == .violated("historyAtZero"))
        #expect(report.trace?.steps.map(\.action) == [nil, "advance"])
    }

    @Test("A goal the view hides is not reached, and a failing claim says so")
    func viewedGoals() async throws {
        let report = try await #check(ViewedHistoryReport.self, claims: \.historyAtOne, failing: \.historyAtTwo,
                                      view: \.phaseIdentity, maximumStates: 3)
        #expect(report.claims["historyAtOne"] == .reached)
        #expect(report.claims["historyAtTwo"] == .notReached)
    }

    @Test("The full search finds history 2")
    func fullHistory() async throws {
        let report = try await #check(ViewedHistoryReport.self, claims: \.historyBelowTwo, failing: \.historyBelowTwo,
                                      maximumStates: 3)
        #expect(report.outcome == .violated("historyBelowTwo"))
        #expect(report.trace?.steps.map(\.action) == [nil, "advance", "advance"])
        #expect(report.trace?.steps.map { $0.state["history"] } == ["0", "1", "2"])
    }

    @Test("The constraints leave one start and no successors")
    func constraintScope() async throws {
        let report = try await #check(ConstraintReport.self, maximumStates: 1)
        #expect(report.gateNotice == nil)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 1)
    }

    @Test("The clock exhausts both states with a valid range")
    func brokenMidnight() async throws {
        let report = try await #check(BrokenMidnightReport.self, maximumStates: 3)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 2)
    }

    @Test("A public graph report with no selected requirements makes no claim")
    func emptySelection() throws {
        let report = try ViewedHistoryReport.Machine.makeMachine()
            .checkReport(properties: [], checkDeadlock: false, maximumStates: 3)
        guard case .exhausted = report.outcome else {
            Issue.record("Expected the full search to exhaust three states")
            return
        }
        #expect(report.searchIdentity == .fullSnapshot)
        #expect(report.propertyResults.isEmpty)
        #expect(report.deadlockResult == nil)
        #expect(report.publicActions.isEmpty)
        #expect(report.selectionSummary == .noRequirements)
    }
}
