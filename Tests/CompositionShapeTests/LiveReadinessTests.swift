@_spi(Checking) @testable import SwiftTLA
import Testing

struct LiveReadinessTests {
    private func expectAssertion(_ read: () throws -> Void) {
        do {
            try read()
            Issue.record("Expected an assertion failure from the enabled branch")
        } catch NativeMachineEvaluationError.assertionFailed {
            return
        } catch {
            Issue.record("Unexpected evaluation error: \(error)")
        }
    }

    @Test func aSilentWitnessEndsTheLiveProbeButCheckingFindsTheLaterFault() throws {
        var machine = try ReadinessTree.Machine.makeMachine()
        try machine.step(.arm(failAt: 1))
        let before = machine.snapshot
        let live = try machine._liveState
        #expect(!live.isIdle && !live.left.isIdle)
        #expect(live.right.isIdle)
        expectAssertion { _ = try machine.isIdle }
        expectAssertion { _ = try machine.successors() }
        #expect(machine.snapshot == before)
    }

    @Test func aFirstFaultCannotBeHiddenByALaterSilentSuccess() throws {
        var machine = try ReadinessTree.Machine.makeMachine()
        try machine.step(.arm(failAt: 0))
        expectAssertion { _ = try machine._liveState }
    }

    @Test func exhaustiveReadsReportTheSameFirstFaultAsExploration() throws {
        var machine = try ReadinessTree.Machine.makeMachine()
        try machine.step(.arm(failAt: 3))
        let first = try #require(throws: NativeMachineEvaluationError.self) { _ = try machine.successors() }
        #expect(throws: first) { _ = try machine.isIdle }
        #expect(throws: first) { _ = try machine._liveState }
    }

    @Test func aLeftWitnessCannotSkipTheRightSubtree() throws {
        var machine = try ReadinessTree.Machine.makeMachine()
        try machine.step(.both)
        expectAssertion { _ = try machine._liveState }
    }

    @Test func strictExecutionStillRejectsAnUnresolvedChoice() throws {
        var machine = try ReadinessTree.Machine.makeMachine()
        #expect(throws: GeneratedMachineError.ambiguousAction) {
            try machine.sendTakingOnlyOutcome(.arm(failAt: 2))
        }
    }

    @Test func actorAndSinkObserveRawEnablednessAtEachDepth() async throws {
        let actor = try await ReadinessTree.Machine.Actor()
        let start = try await actor.model
        #expect(start.isIdle && start.left.isIdle && start.right.isIdle)
        try await actor.send(.arm(failAt: 2))
        let after = try await actor.model
        #expect(!after.isIdle && !after.left.isIdle && after.right.isIdle)

        var machine = try ReadinessTree.Machine.makeMachine()
        var committed = 0
        var rows: [[Bool]] = []
        let ran = try _pickingChoices {
            try machine._liveRunOnModel(.arm(failAt: 2), everyStep: true,
                                        guarded: true, committed: &committed) { _, step in
                let model = try step._liveState
                rows.append([model.isIdle, model.left.isIdle, model.right.isIdle])
            }
        }
        #expect(ran)
        #expect(committed == 1)
        #expect(rows == [[false, false, true]])
    }
}
