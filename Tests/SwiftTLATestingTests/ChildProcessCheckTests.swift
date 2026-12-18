import SwiftTLATesting
import Testing

/// `#check` runs the model in a child process and returns its report: a model that holds passes with its counts, a
/// violated invariant fails with the checker's report and still returns the counts, and a trap in the author's code
/// fails with the action, its arguments, the state and the trace, and returns no report.
@Suite("A model check in a child process reports violations and traps")
struct ChildProcessCheckTests {
    @Test("a model whose invariant holds passes and reports its three states")
    func holds() async throws {
        let report = try await #check(CyclingCounter.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 3)
        #expect(report.transitions == 3)
        #expect(report.depth == 3)
        #expect(report.claimsHeld == ["belowThree"])
        #expect(report.constraintsApplied.isEmpty)
        #expect(report.fairnessAssumed.isEmpty)
    }

    @Test("a model that only has to pass needs no assertion on the report")
    func holdsWithoutAssertions() async throws {
        try await #check(CyclingCounter.self)
    }

    @Test("the report names the constraints and the fairness the search used")
    func constraintsAndFairness() async throws {
        let report = try await #check(ConstrainedCyclingCounter.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 3)
        #expect(report.constraintsApplied == ["belowFive", "changes"])
        #expect(report.fairnessAssumed.count == 1)
        #expect(report.fairnessAssumed.first?.hasPrefix("weak ") == true)
        #expect(report.fairnessAssumed.first?.contains("advance") == true)
    }

    @Test("a violated invariant fails with the checker's report and still returns the report")
    func invariantViolation() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(OvershootingCounter.self)
        } matching: { issue in
            issue.comments.contains { comment in
                comment.rawValue.contains("OvershootingCounter failed its check.") && comment.rawValue.contains("VIOLATED")
            }
        }
        #expect(report?.outcome == .violated("belowThree"))
        #expect(report?.claimsHeld.isEmpty == true)
    }

    @Test("an overflow in an action names the action and the state it started from")
    func overflow() async throws {
        try await withKnownIssue {
            _ = try await #check(OverflowingCounter.self)
        } matching: { issue in
            issue.error is CheckReportUnavailable || issue.comments.contains { comment in
                comment.rawValue.contains("OverflowingCounter trapped in action increment from state")
                    && comment.rawValue.contains("The trace to this state:")
            }
        }
    }

    @Test("a missing dictionary key names the action's arguments")
    func missingKey() async throws {
        try await withKnownIssue {
            _ = try await #check(TicketOffice.self)
        } matching: { issue in
            issue.error is CheckReportUnavailable
                || issue.comments.contains { $0.rawValue.contains("TicketOffice trapped in action sell(seat: 3) from state") }
        }
    }
}
