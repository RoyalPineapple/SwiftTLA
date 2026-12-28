@testable import CheckFixtures
import SwiftTLATesting
import Testing

struct ExcludedInitialClaimTests {
    @Test("The single observed raw start breaks safety before admission")
    func excludedStart() async throws {
        let report = try await #check(ExcludedInitialClaim.self, claims: \.alwaysSafe, failing: \.alwaysSafe)
        #expect(report.outcome == .violated("alwaysSafe"))
        #expect(report.distinctStates == 0)
        #expect(report.transitions == 0)
        #expect(report.trace?.steps.count == 1)
        #expect(report.trace?.steps.first?.state["x"] == "1")
        #expect(report.trace?.steps.first?.action == nil)
        #expect(report.trace?.cycleStart == nil)
    }
}
