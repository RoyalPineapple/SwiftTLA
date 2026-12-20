import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

struct LinkedCopiesCheckTests {
    @Test("The two addressed deliveries replay with the check's id bound")
    func deliveryReplay() async throws {
        var finding: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            finding = try await #check(LinkedCopiesRoom.self, copies: [\.$lamps: 2])
        } matching: { $0.comments.contains { $0.rawValue.contains("violated unanswered") } }
        let report = try #require(finding)
        #expect(report.copies == ["lamps": 2])
        #expect(report.trace?.steps.count == 4)
        #expect(report.description.contains("lamps[CopiesLamp1]"), "\(report)")
        #expect(report.description.contains("lampSaid"))
        let machine = try report.replay(on: LinkedCopiesRoom.Machine.self)
        #expect(try machine._systemModel().answered)
    }
}
