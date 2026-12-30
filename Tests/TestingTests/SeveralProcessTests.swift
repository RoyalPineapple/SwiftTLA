@testable import CheckFixtures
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
        var machine = try Commit(configuredWith: .init())
        var schedule = _TurnOrder()
        try MachineRun<Commit>.run(&machine, input: nil, schedule: &schedule) { _, _ in }
        // Two prepares, the decision and two learns.
        #expect(schedule.execution.committed == 5)
        let model = try machine._systemModel()
        #expect(model.position.coordinator == .finished)
        #expect(model.position.participant == [0: .finished, 1: .finished])
        #expect(model.decided && model.prepared == [0, 1])
        // The formal state names the end of every process `Done`, as the exported TLA+ does.
        let formal = try machine.formalProjection(of: machine.snapshot)
        let coordinator = try #require(TLAStateProjection.Token(validating: "position_coordinator"))
        let participant = try #require(TLAStateProjection.Token(validating: "position_participant"))
        #expect(formal.value(for: coordinator) == .string("Done"))
        #expect(formal.value(for: participant) == .function([.int(0): .string("Done"), .int(1): .string("Done")]))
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

/// How several processes combine with instance processes, fairness, stopping, settings, outputs and members.
@Suite("Several processes combine with the rest of a model")
struct SeveralProcessCombinationTests {
    @Test("Two instance processes each run their own region")
    func instanceProcessesKeepTheirRegions() async throws {
        let report = try await #check(TwoRegions.self)
        #expect(report.outcome == .held)
        // x and y each 0 or 1, and each position follows its value.
        #expect(report.distinctStates == 4)
    }

    @Test("Each process is fair on its own: a spinning process cannot starve another")
    func fairnessIsPerProcess() async throws {
        let report = try await #check(SpinnerAndFinisher.self)
        #expect(report.outcome == .held)
        // `ticked` either way, the finisher waiting or finished.
        #expect(report.distinctStates == 4)
    }

    @Test("@Unfair on the second process's step lets the first run for ever")
    func unfairStepInTheSecondProcess() async throws {
        var report: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            report = try await #check(SpinnerAndUnfairFinisher.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("SpinnerAndUnfairFinisher violated finisherFinishes.") }
        }
        #expect(report?.outcome == .violated("finisherFinishes"))
    }

    @Test("A process that cannot finish beside one that has finished is a stop")
    func oneStuckProcessStops() async throws {
        var report: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            report = try await #check(StuckBesideFinished.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("StuckBesideFinished stopped:") }
        }
        #expect(report?.outcome == .stopped)
    }

    @Test("Once every process has finished, the model has ended, not stopped")
    func everyProcessFinishedIsAnEnd() async throws {
        let report = try await #check(WaitThenFinish.self)
        #expect(report.outcome == .held)
        // Start; `left` finished; both finished.
        #expect(report.distinctStates == 3)
        #expect(report.claims["bothFinished"] == .reached)
    }

    @Test("A family's members can come from a setting")
    func familyFromASetting() async throws {
        let report = try await #check(ConfiguredWorkers.self, configuration: .init(workers: [0, 1]))
        #expect(report.outcome == .held)
        // Each subset of `done` with the auditor waiting, and the auditor finished once both are done.
        #expect(report.distinctStates == 5)
    }

    @Test("Outputs from the steps of two processes all reach the app")
    func outputsFromTwoProcesses() throws {
        var machine = try TwoDoors(configuredWith: .init())
        var schedule = _TurnOrder()
        var doors: [Int] = []
        try MachineRun<TwoDoors>.run(&machine, input: nil, schedule: &schedule) { outputs, _ in
            for case .rang(let door) in outputs { doors.append(door) }
        }
        #expect(schedule.execution.committed == 2)
        #expect(doors.sorted() == [0, 1])
    }

    @Test func aFamilyBindsEachMemberAtTheSameTurnSite() throws {
        let holder = try _CheckedSubject<CommitHolder>(configuredWith: .init())._systemModel()
        let turns = holder._turnList
        // Both prepare(id:) offers share one scheduling site, as do the two learns.
        try #require(turns.map(\.number) == [1, 1, 2, 2, 3])
        #expect(turns[0] != turns[1])
        var state = holder
        let early = state._take(turns[4])
        #expect(!early)
        #expect(state.structuralIdentity == holder.structuralIdentity)
        for id in 0...1 {
            let committed = state._take(turns[id])
            try #require(committed)
            #expect(state.commit.prepared == Set(0...id))
            #expect(state.commit.position.participant[id] == .learn)
            let repeated = state._take(turns[id])
            #expect(!repeated)
        }
        let decided = state._take(turns[4])
        try #require(decided)
        for id in 0...1 {
            let learned = state._take(turns[2 + id])
            try #require(learned)
        }
        #expect(state.commit.position.participant == [0: .finished, 1: .finished])
        #expect(state.commit.position.coordinator == .finished)
        #expect(holder.commit.prepared.isEmpty)
    }

    @Test("A model can hold a member with several processes")
    func heldMemberWithSeveralProcesses() async throws {
        let report = try await #check(CommitHolder.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 8)
    }
}
