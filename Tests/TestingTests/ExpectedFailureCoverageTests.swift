@testable import SwiftTLATesting
import Testing

/// A check that stops at its expected failure must not pass while other claims are still open.
struct ExpectedFailureCoverageTests {
    @Test("an expected failure does not pass a check that left another claim undecided")
    func undecidedClaimFailsTheTest() async throws {
        var report: CheckReport?
        await withKnownIssue {
            report = try await #check(ExpectedFailureClimber.self, claims: \.small, \.bounded, failing: \.small)
        }
        let checked = try #require(report)
        #expect(checked.claims["small"] == .violated)
        #expect(checked.claims["bounded"] == .undetermined)
        #expect(checked.surprise(failing: ["small"])?.contains("Not decided, and not named in `failing:`: bounded.") == true)
    }
}
