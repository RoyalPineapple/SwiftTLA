import CheckFixtures
import SwiftTLATesting
import Testing

@Suite("A TLA+ name may start with a digit")
struct DigitLeadingNameTests {
    @Test("a variable, an action and an invariant keep names like 2avSent")
    func checks() async throws {
        let report = try await #check(DigitLeadingNames.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 2)
    }
}
