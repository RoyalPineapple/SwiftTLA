@testable import CheckFixtures
import SwiftTLATesting
import Testing

/// `#check` on a model with only settings and assumptions runs the author's own getters in a child process, so a
/// Swift trap in one is a crash in that assumption, as it is in the app.
@Suite("An assumption-only model is checked by running its own getters")
struct AssumptionCheckTests {
    @Test("a range that Swift traps on is a crash in the assumption, not a held claim")
    func rangeTrap() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(RangeTrap.self, configuration: .init(n: 2))
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("RangeTrap crashed in assumption ok") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("expected a crash, got \(String(describing: report?.outcome))")
            return
        }
        #expect(crash.during == "assumption ok")
        #expect(crash.message?.contains("Range requires lowerBound <= upperBound") == true)
        #expect(report?.claims == ["ok": .undetermined])
    }

    @Test("assumptions that hold pass, each reported held")
    func holds() async throws {
        let report = try await #check(OrderedLimits.self, configuration: .init(low: 1, high: 2))
        #expect(report.outcome == .held)
        #expect(report.claims == ["lowIsPositive": .held, "ordered": .held])
    }

    #if compiler(>=6.3)
    @Test("assumptions use the test case's own input", arguments: [1, 2])
    func parameterized(low: Int) async throws {
        let report = try await #check(OrderedLimits.self, configuration: .init(low: low, high: low + 1))
        #expect(report.outcome == .held)
        #expect(report.claims == ["lowIsPositive": .held, "ordered": .held])
    }
    #endif

    @Test("the first false assumption fails the check, and the ones after it do not run")
    func violated() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(OrderedLimits.self, configuration: .init(low: 0, high: -1))
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("OrderedLimits violated lowIsPositive.") }
        }
        #expect(report?.outcome == .violated("lowIsPositive"))
        #expect(report?.claims == ["lowIsPositive": .violated, "ordered": .undetermined])
    }
}
