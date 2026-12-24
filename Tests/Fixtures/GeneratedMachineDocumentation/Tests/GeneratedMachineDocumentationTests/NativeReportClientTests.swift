import SwiftTLA
import SwiftTLATesting
import Testing

struct NativeReportClientTests {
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
