@testable import GeneratedMachineDocumentation
import SwiftTLA

// BEGIN save-badge-exploration
import SwiftTLATesting
import Testing

@Test func theSavedBadgeTellsTheTruth() async throws {
    let report = try await #check(SaveBadge.self, stopping: .allowed, maximumStates: 64)

    print(report)
    #expect(report.outcome == .held)
}
// END save-badge-exploration

// BEGIN save-badge-regression
@Test func finishingAnOlderSaveLeavesNewEditsUnsaved() throws {
    var editor = try SaveBadge.Machine.makeMachine()

    try editor.send(.edit)
    try editor.send(.save)
    try editor.send(.edit)
    try editor.send(.finished)

    #expect(editor.state.saved == 1)
    #expect(editor.state.edited == 2)
    #expect(!editor.state.clean)
}
// END save-badge-regression

// Run both guide tests with the documented repair applied.
private typealias SaveBadge = RepairedSaveBadge

struct SaveBadgeEvidenceTests {
    @Test("The guide's broken badge is exposed, and its trace replays through public send")
    func saveBadgeCounterexampleReplays() async throws {
        var found: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            found = try await #check(GeneratedMachineDocumentation.SaveBadge.self, stopping: .allowed, maximumStates: 64)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("violated honestBadge") }
        }
        let report = try #require(found)
        #expect(report.outcome == .violated("honestBadge"))
        #expect(report.claims == ["honestBadge": .violated])
        #expect(report.maximumStates == 64)
        #expect(report.stoppingAllowed)
        let trace = try #require(report.trace)
        #expect(trace.steps.map(\.action) == [nil, "edit", "save", "edit", "finished"])
        #expect(trace.steps.last?.state == [
            "edited": "2", "sent": "1", "saved": "1", "saving": "false", "clean": "true"
        ])

        var editor = try GeneratedMachineDocumentation.SaveBadge.Machine.makeMachine()
        for action: GeneratedMachineDocumentation.SaveBadge.Action in [.edit, .save, .edit, .finished] {
            try editor.send(action)
        }
        #expect(editor.state.edited == 2)
        #expect(editor.state.sent == 1)
        #expect(editor.state.saved == 1)
        #expect(!editor.state.saving)
        #expect(editor.state.clean)
    }

    @Test("The repaired badge is undetermined when the check stops at its state limit")
    func saveBadgeStateLimitIsInconclusive() async throws {
        var found: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            found = try await #check(RepairedSaveBadge.self, stopping: .allowed, maximumStates: 1)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("RepairedSaveBadge") }
        }
        let report = try #require(found)
        #expect(report.outcome == .stateLimitReached)
        #expect(report.claims["honestBadge"] == .undetermined)
    }
}
