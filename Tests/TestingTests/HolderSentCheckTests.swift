@testable import CheckFixtures
import SwiftTLA
import SwiftTLATesting
import Testing

/// `HeldSummer.sum(values:)` has no `@In`: only its holder calls it. Its holder's check covers it; a check of it alone
/// would try no input and pass on nothing, so it is refused.
@Suite struct HolderSentCheckTests {
    @Test func theHoldersCheckRunsTheMemberWithWhatTheHolderSends() async throws {
        let report = try await #check(SumAsker.self)
        #expect(report.outcome == .held)
        // Hand-derived in HolderSentFixtures.swift, and TLC's count for the export.
        #expect(report.distinctStates == 9)
    }

    @Test func theMemberAloneIsNotChecked() async {
        await withKnownIssue {
            await #expect(throws: CheckReportUnavailable.self) { _ = try await #check(HeldSummer.self) }
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix(
                "HeldSummer takes values only its holder sends (`sum`'s `values`), so it is checked inside the model that holds it") }
        }
    }
}
