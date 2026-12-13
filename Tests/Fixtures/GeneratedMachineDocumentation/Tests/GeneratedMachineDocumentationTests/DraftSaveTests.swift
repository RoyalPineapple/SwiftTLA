import GeneratedMachineDocumentation
import SwiftTLA
import Testing

struct DraftSaveTests {
    @Test("The checker finds an acknowledgment arriving after the next edit, and public send replays it")
    func discoversAndReplaysAStaleAcknowledgment() throws {
        let start = try DraftSave.Machine.makeMachine(configuration: .init(acknowledgeEveryEdit: true))
        let report = try start.checkReport(properties: [.truthfulBadge], checkDeadlock: false, maximumStates: 2_048)
        guard case .counterexample(let witness) = report.outcome else {
            Issue.record("Expected an acknowledgment to hide an unsaved edit: \(report)")
            return
        }
        #expect(report.coverage.stopReason == .counterexample)
        #expect(report.coverage.searchIdentity == .fullSnapshot)
        #expect(report.coverage.propertyResults[.truthfulBadge]?.observed == .violated)
        #expect(witness.trace.compactMap(\.action) == [.edit, .save, .edit, .acknowledged(request: 1)])
        #expect(witness.invariantLocation(for: .truthfulBadge) != nil)
        let replay = try witness.replay(from: start)
        #expect(replay.dispatch == .publicSend)
        #expect(replay.machine.snapshot == witness.trace.last?.state)
        #expect(replay.machine.state.revision == 2)
        #expect(replay.machine.state.savedRevision == 1)
        #expect(replay.machine.state.looksSaved)
    }

    @Test("The repaired check exhausts the same scope and the stale acknowledgment leaves the badge dirty")
    func repairedBadgeIsTruthfulWithinTheFiniteModel() throws {
        let start = try DraftSave.Machine.makeMachine(configuration: .init(acknowledgeEveryEdit: false))
        let report = try start.checkReport(properties: [.truthfulBadge], checkDeadlock: false, maximumStates: 2_048)
        #expect(report.startingSnapshots == [start.snapshot])
        #expect(report.coverage.context.startingSelection == .currentSnapshot)
        #expect(report.coverage.searchIdentity == .fullSnapshot)
        #expect(report.coverage.stopReason == .exhausted)
        #expect(report.coverage.propertyResults[.truthfulBadge]?.observed == .satisfied)

        var editor = start
        for action in [DraftSave.Action.edit, .save, .edit, .acknowledged(request: 1)] {
            try editor.send(action)
        }
        #expect(editor.state.savedRevision == 1)
        #expect(editor.state.revision == 2)
        #expect(!editor.state.looksSaved)

        let capped = try start.checkReport(properties: [.truthfulBadge], checkDeadlock: false, maximumStates: 1)
        #expect(capped.coverage.stopReason != .exhausted)
        #expect(capped.coverage.propertyResults[.truthfulBadge]?.observed != .satisfied)
    }
}
