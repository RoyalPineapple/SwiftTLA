@testable import CheckFixtures
import SwiftTLA
import SwiftTLATesting
import Testing

/// `HeldSummer.sum(values:)` has no `@In`: only its holder calls it. Its holder's check covers it; a check of it alone
/// would try no input and pass on nothing, so it is refused, and so is the input sent to it alone.
@Suite struct HolderSentCheckTests {
    @Test func aHoldersArgumentNeedsNoDomainCheck() {
        #expect(HeldSummer.Machine._admits(.sum(values: [2, 5]), on: HeldSummer()))
    }

    @Test func theHoldersCheckRunsTheMemberWithWhatTheHolderSends() async throws {
        let report = try await #check(SumAsker.self)
        #expect(report.outcome == .held)
        // Hand-derived in HolderSentFixtures.swift, and TLC's count for the export.
        #expect(report.distinctStates == 9)
    }

    @Test func theMemberAloneIsNotChecked() async {
        await Self.expectRefused("HeldSummer", "`sum`'s `values`") { _ = try await #check(HeldSummer.self) }
    }

    /// Review case F1: `SentMid` holds a member, so the macro reads it without its members; the refusal still comes.
    @Test func aHeldModelThatHoldsAMemberIsNotCheckedAlone() async {
        await Self.expectRefused("SentMid", "`put`'s `value`") { _ = try await #check(SentMid.self) }
    }

    @Test func theHolderFindsWhatItsValuesBreak() async throws {
        let report = try await #check(SentTop.self, failing: \.mid.small)
        #expect(report.outcome != .held)
    }

    /// Review case F3: the app cannot send it alone either, since no check covered it there.
    @Test func anInputOnlyAHolderSendsIsRefusedFromOutside() throws {
        var machine = try HeldSummer.Machine.makeMachine()
        #expect(throws: MachineRunError.sentByHolder) { try machine.send(.sum(values: [1])) }
    }

    private static func expectRefused(_ model: String, _ parameter: String, _ check: () async throws -> Void) async {
        await withKnownIssue {
            await #expect(throws: CheckReportUnavailable.self) { try await check() }
        } matching: { issue in
            issue.comments.contains {
                $0.rawValue.hasPrefix("\(model) takes values only its holder sends (\(parameter)), so it is checked inside the model")
            }
        }
    }
}
