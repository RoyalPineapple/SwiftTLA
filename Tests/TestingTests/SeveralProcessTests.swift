@testable import SwiftTLA
import SwiftTLATesting
import Testing

/// A model with several `@Process` declarations: each process keeps its own position, is fair on its own, and the
/// model stops only once every process has finished.
@Suite("Several processes in one model each keep their own position")
struct SeveralProcessTests {
    @Test("Two participants and a coordinator reach eight states and every participant learns the decision")
    func commitHolds() async throws {
        let report = try await #check(Commit.self)
        #expect(report.outcome == .held)
        // Before the decision: one state for each subset of `prepared`. After it: each participant at `learn` or
        // finished.
        #expect(report.distinctStates == 8)
        #expect(report.claims["decidesAfterEveryonePrepared"] == .held)
        #expect(report.claims["learnsOnlyADecision"] == .held)
        #expect(report.claims["everyoneLearns"] == .held)
    }

    @Test("A coordinator that decides after one participant prepared breaks the invariant")
    func earlyDecisionIsFound() async throws {
        var report: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            report = try await #check(CommitBeforeEveryonePrepared.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("CommitBeforeEveryonePrepared violated decidesAfterEveryonePrepared.") }
        }
        #expect(report?.outcome == .violated("decidesAfterEveryonePrepared"))
    }

    @Test("Running the machine takes every process to its end")
    func runFinishesEveryProcess() throws {
        var machine = try Commit.Machine.makeMachine()
        var committed = 0
        try MachineRun<Commit.Machine>.run(&machine, input: nil, committed: &committed) { _, _ in }
        // Two prepares, the decision and two learns.
        #expect(committed == 5)
        let model = try machine._systemModel()
        #expect(model.position.coordinator == .finished)
        #expect(model.position.participant == [0: .finished, 1: .finished])
        #expect(model.decided && model.prepared == [0, 1])
    }

    @Test("Two single processes and an input: the reader keeps what it read until its next step")
    func relayHolds() async throws {
        let report = try await #check(RequestRelay.self)
        #expect(report.outcome == .held)
        // Before the request the ticker has or has not ticked. After it the reader is at `read`, at `write` holding 3,
        // or finished, again with or without the tick.
        #expect(report.distinctStates == 8)
        #expect(report.claims["copiesWhatItRead"] == .held)
        #expect(report.claims["readsOnlyARequest"] == .held)
        #expect(report.claims["copiesARequest"] == .held)
    }
}
