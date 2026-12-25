@testable import CheckFixtures
import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

struct MemberCopiesCheckTests {
    @Test("The report says the check is bounded, and the trace names the copy")
    func bounded() async throws {
        var finding: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            finding = try await #check(CopiesRoom.self, copies: [\.lamps: 2])
        } matching: { $0.comments.contains { $0.rawValue.contains("violated litCounted") } }
        let report = try #require(finding)
        #expect(report.copies == ["lamps": 2])
        #expect(report.bounds == ["2 lamps at once"])
        #expect(report.description.contains("Bounded: 2 lamps at once"), "\(report)")
        let steps = try #require(report.trace).steps
        #expect(steps.count == 4, "\(report)")
        #expect(steps.last?.state["self.lit"] == "1", "\(report)")
        #expect(steps.map { $0.state["lamps[CopiesLamp1].on"] } == [nil, "false", "true", nil], "\(report)")
        #expect(report.description.contains("handle self.lampSaid"), "\(report)")
    }
}
