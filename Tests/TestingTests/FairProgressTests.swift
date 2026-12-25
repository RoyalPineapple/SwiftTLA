@testable import CheckFixtures
import SwiftTLATesting
import Testing

/// A fair step of a composed model makes progress when it changes any variable, as `WF_vars` in the export says: the
/// model's own fields, a member it owns, or a queue.
struct FairProgressTests {
    @Test("A fair action that changes only an owned member makes progress")
    func ownedMemberOnly() async throws {
        let report = try await #check(FairTallyHolder.self)
        #expect(report.outcome == .held)
        #expect(!(report.fairnessAssumed ?? []).contains { $0.contains("projected progress") })
    }

    @Test("A fair step that may change only an owned member allows a run that never finishes")
    func choiceOfOwnedMember() async throws {
        var report: CheckReport?
        try await withKnownIssue {
            report = try await #check(FairChoiceHolder.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("FairChoiceHolder violated finished") }
        }
        #expect(report?.outcome == .violated("finished"))
    }

    @Test("A member's fair turn whose only effect is a queued output makes progress")
    func queuedOutputOnly() async throws {
        let report = try await #check(AnnouncementListener.self)
        #expect(report.outcome == .held)
    }
}
