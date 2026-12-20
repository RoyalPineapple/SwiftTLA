@testable import SwiftTLA
import Testing

/// A model with a `@Process` is a member of a model with members. Its actions are inputs; the turns of its process are
/// inside steps of the model holding it, numbered after its wires and taken only by it, as a nested model's deliveries
/// are. Its fairness marks reach the holder's fairness, and a claim reads where its process stands.
struct ProcessMemberModelTests {
    /// The graph of a check of `machine` that reaches no failure.
    private func graph<Machine: StateMachine>(_ machine: Machine) throws -> ReachabilityGraph<Machine>? {
        let report = try machine.checkReport(properties: [], checkDeadlock: false, maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("exploration did not finish:\n\(report)")
            return nil
        }
        return graph
    }

    private func edges<Machine: StateMachine>(_ graph: ReachabilityGraph<Machine>) -> Int {
        graph.transitions.values.reduce(0) { $0 + $1.count }
    }

    /// The system's action whose formal call is `name`, among the candidates at `machine`'s state.
    private func action<Machine: StateMachine>(named name: String, at machine: Machine) throws -> Machine.Action? {
        try machine.actionCandidates().first { try machine.formalCall(for: $0).name == name }
    }

    @Test("The process's turns are inside steps: the office takes the steps of the same office written as one model")
    func processMemberMatchesFlatModel() throws {
        // The hand count. A post hands the worker its job inside the step, so a state is (posted s, where the process
        // stands p); the worker holds s jobs before `start` and s - 1 after, and done is 1 exactly at finished.
        //   p = start: s = 0, 1, 2: 3 states. p = finish or finished: s = 1, 2: 2 states each. 7 states.
        // Transitions: post where s < 2: 2 at start, 1 at finish, 1 at finished: 4; start where s > 0: 2; finish: 2.
        // 8 transitions.
        #expect(Worker.Machine._systemInsideStepCount == 2)
        #expect(Office.Interleaving._systemInsideStepCount == 2)
        #expect(WorkDesk.Interleaving._systemInsideStepCount == 2)
        #expect(NestedOffice.Interleaving._systemInsideStepCount == 2)
        guard let office = try graph(Office.Interleaving.makeMachine()),
              let nested = try graph(NestedOffice.Interleaving.makeMachine()),
              let flat = try graph(FlatOffice.Machine.makeMachine()) else { return }
        #expect(office.transitions.count == 7)
        #expect(edges(office) == 8)
        #expect(flat.transitions.count == 7)
        // The model written alone also takes the step that ends a finished process, which leaves the state as it is:
        // one more edge at each of the two finished states. The model with members has no such step.
        #expect(edges(flat) == 10)
        #expect(flat.transitions.reduce(0) { sum, entry in sum + entry.value.filter { $0.target == entry.key }.count } == 2)
        // One wall further in, the worker adds no state and no step.
        #expect(nested.transitions.count == 7)
        #expect(edges(nested) == 8)
    }

    @Test("A quiet system with finished processes is not stopped, also through nested members")
    func finishedProcessesDoNotStopTheSystem() throws {
        let office = try Office.Interleaving.makeMachine()
        let nested = try NestedOffice.Interleaving.makeMachine()
        #expect(try office._hasUnfinishedProcess)
        #expect(try nested._hasUnfinishedProcess)
        let report = try office.checkReport(properties: [], checkDeadlock: true, maximumStates: 100)
        let nestedReport = try nested.checkReport(properties: [], checkDeadlock: true, maximumStates: 100)
        guard case .exhausted(let graph) = report.outcome, case .exhausted(let nestedGraph) = nestedReport.outcome else {
            Issue.record("a finished process was reported as stopped")
            return
        }
        #expect(graph.deadlockedStates.isEmpty)
        #expect(nestedGraph.deadlockedStates.isEmpty)
    }

    @Test("A turn is an inside step under the member's role, and the member's own steps run it")
    func turnIsAnInsideStep() throws {
        var office = try Office.Interleaving.makeMachine()
        let start = try #require(try action(named: "worker_start", at: office))
        #expect(try !office.isEnabled(start))
        try office.step(.post)
        #expect(try office.isEnabled(start))
        try office.step(start)
        let finish = try #require(try action(named: "worker_finish", at: office))
        try office.step(finish)
        let model = try office._systemModel()
        #expect(model.worker.position == .finished)
        #expect(model.worker.done == 1 && model.worker.jobs == 0)
        // A finished process takes no turn. The worker still takes jobs, which it holds.
        #expect(try !office.isEnabled(start) && !office.isEnabled(finish))
        try office.step(.post)
        #expect(try office._systemModel().worker.jobs == 1)
    }

    @Test("A running office takes the input, then the two turns, round robin, until it is quiet")
    func runDrainsTheTurns() throws {
        var run = MachineRun<Office.Interleaving>()
        var office = try Office.Interleaving.makeMachine()
        let input = try run.input(.post, to: office)
        office = input.machine
        var outputs = input.requests
        var picks: [Int] = []
        while let next = try run.next(after: office) {
            office = next.outcome.machine
            outputs += next.outcome.requests
            picks.append(next.number)
            try #require(picks.count < 10, "the office does not become quiet")
        }
        // `start` (step 1), then `finish` (step 2). Nothing leaves the office.
        #expect(picks == [1, 2])
        #expect(outputs.isEmpty)

        // `send(_:)` takes the same steps.
        var sent = try Office.Interleaving.makeMachine()
        #expect(try sent.send(.post).isEmpty)
        #expect(sent.snapshot == office.snapshot)
        #expect(try sent._systemModel().worker.position == .finished)
        // The second job is held: the process has finished.
        #expect(try sent.send(.post).isEmpty)
        #expect(try sent._systemModel().worker.jobs == 1)
        #expect(sent.snapshot.queues.isEmpty)

        // One wall further in, the run is the same.
        var nested = try NestedOffice.Interleaving.makeMachine()
        #expect(try nested.send(.post).isEmpty)
        #expect(try nested._systemModel().desk.worker.position == .finished)
    }

    @Test("The member's @Fair process is weakly fair in the system, at every depth")
    func processFairnessReachesTheSystem() throws {
        let office = try Office.Interleaving.makeMachine()
        let fairness = try office.fairnessConditions()
        let worker = fairness.filter { $0.name.hasPrefix("worker.") }
        #expect(!worker.isEmpty, "\(fairness.map(\.name))")
        #expect(worker.allSatisfy { !$0.isStrong })
        let start = try #require(try action(named: "worker_start", at: office))
        let finish = try #require(try action(named: "worker_finish", at: office))
        #expect(worker.contains { $0.matches(start) } && worker.contains { $0.matches(finish) })
        #expect(!worker.contains { $0.matches(.post) })

        let nested = try NestedOffice.Interleaving.makeMachine()
        let inner = try nested.fairnessConditions().filter { $0.name.hasPrefix("desk.worker.") }
        #expect(!inner.isEmpty)
        let nestedStart = try #require(try action(named: "desk_worker_start", at: nested))
        #expect(inner.contains { $0.matches(nestedStart) })
    }

    @Test("A claim of the office reads where the worker's process stands")
    func claimReadsThePosition() throws {
        let report = try Office.Machine.ValidationScenario.run("office",
            checking: [.finishedOnlyWhenDone, .workerFinished], deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted = report.outcome else {
            Issue.record("the office's claims did not hold:\n\(report)")
            return
        }
        let nested = try NestedOffice.Machine.ValidationScenario.run("nested",
            checking: [.finishedOnlyWhenDone], deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted = nested.outcome else {
            Issue.record("the nested office's claim did not hold:\n\(nested)")
            return
        }
    }
}
