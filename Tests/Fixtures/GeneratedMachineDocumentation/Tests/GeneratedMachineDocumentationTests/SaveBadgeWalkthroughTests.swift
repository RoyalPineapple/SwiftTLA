@testable import GeneratedMachineDocumentation
import SwiftTLA

// BEGIN save-badge-exploration
import Testing

@Test func theSavedBadgeTellsTheTruth() throws {
    let start = try SaveBadge.Machine.makeMachine()
    let report = try start.checkReport(
        properties: [.honestBadge],
        checkDeadlock: false,
        maximumStates: 64
    )

    print(report)

    if case .counterexample(let witness) = report.outcome {
        let replay = try witness.replay(from: start, sending: { try $0.send($1) })
        let state = replay.machine.state
        Issue.record("Badge says Saved at revision \(state.edited), but disk has \(state.saved)")
        return
    }

    guard case .exhausted = report.outcome else {
        Issue.record("The search stopped before it finished")
        return
    }
    #expect(report.propertyResults[.honestBadge]?.observed == .satisfied)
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
    @Test("The guide's broken badge is exposed and reproduced through public send")
    func saveBadgeCounterexampleReplays() throws {
        let start = try GeneratedMachineDocumentation.SaveBadge.Machine.makeMachine()
        let report = try start.checkReport(properties: [.honestBadge], checkDeadlock: false, maximumStates: 64)
        #expect(report.startingSnapshots == [start.snapshot])
        #expect(report.searchIdentity == .fullSnapshot)
        #expect(report.maximumStates == 64)
        #expect(report.checking.properties == [.honestBadge])
        #expect(!report.checking.checkDeadlock)
        #expect(report.propertyResults[.honestBadge]?.observed == .violated)
        guard case .counterexample(let witness) = report.outcome else {
            Issue.record("Expected the guide's stale-save counterexample: \(report)")
            return
        }
        #expect(witness.transitions.map(\.action) == [.edit, .save, .edit, .finished])
        let replay = try witness.replay(from: start, sending: { try $0.send($1) })
        #expect(replay.machine.snapshot == witness.transitions.last?.after)
        #expect(replay.machine.state.edited == 2)
        #expect(replay.machine.state.sent == 1)
        #expect(replay.machine.state.saved == 1)
        #expect(!replay.machine.state.saving)
        #expect(replay.machine.state.clean)
    }

    @Test("The repaired badge remains undetermined when the walkthrough stops at its state limit")
    func saveBadgeStateLimitIsInconclusive() throws {
        let start = try RepairedSaveBadge.Machine.makeMachine()
        let report = try start.checkReport(properties: [.honestBadge], checkDeadlock: false, maximumStates: 1)
        guard case .incomplete = report.outcome else {
            Issue.record("Expected the one-state limit to interrupt the guide's repaired check: \(report)")
            return
        }
        let result = try #require(report.propertyResults[.honestBadge])
        #expect(result.observed == nil)
        #expect(report.selectionSummary == .undetermined)
    }
}
