import SwiftTLATesting
import Testing

/// The checker reads a `@Temporal` property by calling the author's own property in each state and taking the truth
/// value of one leaf of its formula, whose shape the compiler read from the source.
@Suite("A temporal claim is checked by calling the author's own property")
struct AuthoredTemporalClaimTests {
    @Test("a step claim relates the value before and after each step that changes it")
    func stepClaimHolds() async throws {
        let report = try await #check(ClimbingCounter.self, claims: \.climbs)
        #expect(report.outcome == .held)
        #expect(report.claims["climbs"] == .held)
    }

    @Test("a step claim that a step breaks fails")
    func stepClaimFails() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(ClimbingCounter.self, claims: \.onlyClimbs)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("ClimbingCounter violated onlyClimbs") }
        }
        #expect(report?.outcome == .violated("onlyClimbs"))
    }

    @Test("a temporal method is one claim over each value of its parameter")
    func parameterizedClaim() async throws {
        let report = await #check(ClimbingCounter.self, claims: ClimbingCounter.returnsTo(target:))
        #expect(report.outcome == .held)
    }

    @Test("a conditional formula picks its branch in each starting state")
    func conditionalClaim() async throws {
        let report = try await #check(ClimbingCounter.self, claims: \.startsLow)
        #expect(report.outcome == .held)
    }

    @Test("a leaf that traps in the author's code is a crash")
    func trappingLeaf() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(DividingTemporal.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("DividingTemporal crashed") }
        }
        guard case .crashed = report?.outcome else {
            Issue.record("expected a crash, got \(String(describing: report?.outcome))")
            return
        }
    }
}
