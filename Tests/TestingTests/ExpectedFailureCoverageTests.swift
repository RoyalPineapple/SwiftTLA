@testable import CheckFixtures
@testable import SwiftTLATesting
import Testing

/// A check that stops at its expected failure must not pass while other claims are still open.
struct ExpectedFailureCoverageTests {
    @Test("failing alone selects the expected failure and leaves other claims out")
    func failingSelects() async throws {
        let report = try await #check(ExpectedFailureClimber.self, failing: \.bounded)
        #expect(report.outcome == .violated("bounded"))
        #expect(report.claims == ["bounded": .violated])
        #expect(report.claimsLeftOut == ["small"])
    }

    @Test("an expected failure does not pass a check that left another claim undecided")
    func undecidedClaimFailsTheTest() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(ExpectedFailureClimber.self, claims: \.bounded, failing: \.small)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("Not decided, and not named in `failing:`: bounded.") }
        }
        let checked = try #require(report)
        #expect(checked.claims["small"] == .violated)
        #expect(checked.claims["bounded"] == .undetermined)
        #expect(checked.surprise(failing: ["small"])?.contains("Not decided, and not named in `failing:`: bounded.") == true)
    }

    @Test("An unreached goal must itself be named as an expected failure")
    func unexpectedUnreachedGoal() {
        let checked = CheckReport(model: "goals", outcome: .held,
            claims: ["first": .notReached, "second": .notReached, "third": .reached], claimsLeftOut: [],
            constraintsApplied: [], fairnessAssumed: nil, maximumStates: 4, distinctStates: 1, transitions: 0,
            depth: 0, trace: nil, witnesses: [:])
        #expect(checked.surprise(failing: ["first"]) == "Failed, and not named in `failing:`: second.\n\n")
        #expect(checked.surprise(failing: ["first", "second"]) == nil)
    }
}
