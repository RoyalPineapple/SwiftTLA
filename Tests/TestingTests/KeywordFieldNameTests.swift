import CheckFixtures
import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

// The model is in CheckFixtures, whose target runs the gate: a #check needs the gate record of the model's target.
@Suite("A record field may be a Swift keyword")
struct KeywordFieldNameTests {
    @Test("the gate reads plain call labels and escaped member reads as the same field")
    func checks() async throws {
        let report = try await #check(KeywordFields.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 2)
    }
}
