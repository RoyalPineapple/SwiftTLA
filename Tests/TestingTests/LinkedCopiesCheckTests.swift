@testable import CheckFixtures
import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

struct LinkedCopiesCheckTests {
    @Test("The trace names both addressed deliveries with the check's id bound")
    func addressedDeliveries() async throws {
        var finding: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            finding = try await #check(LinkedCopiesRoom.self, copies: [\.$lamps: 2])
        } matching: { $0.comments.contains { $0.rawValue.contains("violated unanswered") } }
        let report = try #require(finding)
        #expect(report.copies == ["lamps": 2])
        #expect(report.trace?.steps.count == 4)
        #expect(report.description.contains("lamps[CopiesLamp1]"), "\(report)")
        #expect(report.description.contains("lampSaid"))
    }
}
