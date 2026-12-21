@testable import SwiftTLA
import SwiftTLAMacros
@testable import SwiftTLATesting
import Testing

@TLAModel
struct ShortestStopProcess {
    private(set) var phase = 0

    @Process private static func run() async throws {
        try await choose()
        try await finish()
    }

    @Step private mutating func choose() throws {
        let branch = try #oneOf(1...2)
        phase = branch
    }

    @Step private mutating func finish() throws {
        try #when(phase == 1)
        phase = 3
    }
}

@TLAModel
struct ShortestStopOwner {
    @Owned private(set) var job = ShortestStopProcess()

    @Invariant var neverFinished: Bool { job.phase != 3 }
}

struct RootShortestStopTests {
    private typealias Machine = ShortestStopOwner.Machine

    @Test("An unfinished sibling stops one turn before the first source can violate the invariant",
          arguments: [1, 2, 4])
    func shorterStop(workers: Int) throws {
        let starts = try Machine.initialMachines()
        try #require(starts.count == 1)
        let root = starts[0]
        let choices = try root.successors()
        let phases = try choices.map { try $0.machine._systemModel().job.phase }
        try #require(phases == [1, 2])

        let selection = try ClaimSelection<Machine>(model: "ShortestStopOwner", selection: ["neverFinished"])
        let request = CheckRequest<Machine>("ShortestStopOwner", checking: selection.checked, deadlock: .satisfied)
        let search = try request.checkReport(initial: starts, maximumStates: 100, rootWorkers: workers)
        guard case .counterexample(let witness) = search.outcome else {
            Issue.record("Expected a stopped process")
            return
        }
        try #require(witness.violations == [.deadlock])
        try #require(witness.trace.count == 2)
        #expect(witness.trace[1].state == choices[1].machine.snapshot)
        #expect(search.deadlockResult?.observed == .violated)
        let report = try SwiftTLATesting.CheckReport(model: request.name, search: search, describedBy: root, claims: selection)
        #expect(report.outcome == .stopped)
        let steps = try #require(report.trace).steps
        try #require(steps.count == 2)
        let turn = try #require(steps[1].turn)

        // The recorded choice identifies one live outcome of the same process action.
        let replay = try witness.replay(from: root) { machine, action in
            let outcomes = try machine._liveInputOutcomes(action)
            let matching = try outcomes.filter {
                try $0.machine._recordedTurn(action, from: machine.snapshot, to: $0.machine.snapshot) == turn
            }
            machine = try MachineRun<Machine>.only(matching).machine
        }
        let stopped = replay.machine
        let unfinished = try stopped._hasUnfinishedProcess
        let moves = try stopped.successors()
        let isStopped = try stopped._isStopped(hasSuccessor: !moves.isEmpty)
        #expect(unfinished && moves.isEmpty && isStopped)

        // With stopping unselected, the first source's next turn really does fail.
        let safety = CheckRequest<Machine>("ShortestStopOwner", checking: selection.checked, deadlock: nil)
        let longer = try safety.checkReport(initial: starts, maximumStates: 100, rootWorkers: workers)
        let violation = try SwiftTLATesting.CheckReport(model: safety.name, search: longer, describedBy: root, claims: selection)
        #expect(violation.outcome == .violated("neverFinished"))
        #expect(violation.trace?.steps.count == 3)
        let finished = try violation.replay(on: Machine.self)
        let model = try finished._systemModel()
        let stillRunning = try finished._hasUnfinishedProcess
        let remaining = try finished.successors()
        let finishedStopped = try finished._isStopped(hasSuccessor: !remaining.isEmpty)
        #expect(model.job.phase == 3)
        #expect(!stillRunning && remaining.isEmpty && !finishedStopped)
    }
}
