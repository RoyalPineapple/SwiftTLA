@testable import AccessoryReset
import SwiftTLA
import SwiftTLATesting
import Testing

/// The hub and the accessory, checked together as the members of `AccessoryResetPair`.
struct AccessoryResetPairTests {
    @Test("Without the reset notice, a reset leaves the accessory connected to a hub without power")
    func missingResetNoticeBreaksThePolicy() async throws {
        var report: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            report = try await #check(AccessoryResetPair.self, claims: \.accessoryNeedsPower)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("AccessoryResetPair violated accessoryNeedsPower.") }
        }
        #expect(report?.outcome == .violated("accessoryNeedsPower"))
        #expect(report?.claims["accessoryNeedsPower"] == .violated)
        // The hub powered on, the accessory connected (its request reached the hub inside the step), and the hub reset
        // without a notice.
        let last = report?.trace?.steps.last?.state
        #expect(last?["hub.powered"] == "false")
        #expect(last?["accessory.connected"] == "true")
        #expect(last?["hub.sendsResetNotice"] == "false")
    }

    @Test("Once the reset notice is installed, the policy holds, also after a reset that came before it")
    func installedResetNoticeKeepsThePolicy() async throws {
        let report = try await #check(AccessoryResetPair.self,
                                      claims: \.installedNoticeKeepsAccessorySafe, \.resetNoticeInstalled)
        #expect(report.outcome == .held)
        #expect(report.claims["installedNoticeKeepsAccessorySafe"] == .held)
        #expect(report.claims["resetNoticeInstalled"] == .reached)
    }
}
