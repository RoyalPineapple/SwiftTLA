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

    @Test("The process's turns are inside steps: the office takes a post only when the worker's turns have run")
    func processMemberTakesInputsWhenQuiet() throws {
        // The hand count. A post hands the worker its job inside the step, so a state is (posted s, where the process
        // stands p). The office's actor takes an input only between two runs, when none of the worker's turns can run:
        //   (0, start) --post--> (1, start) --start--> (1, finish) --finish--> (1, finished) --post--> (2, finished).
        // At (0, start) `start` waits for a job, so the office is quiet. 5 states, 4 transitions.
        #expect(Worker.Machine._systemInsideStepCount == 2)
        #expect(Office.Interleaving._systemInsideStepCount == 2)
        #expect(WorkDesk.Interleaving._systemInsideStepCount == 2)
        #expect(NestedOffice.Interleaving._systemInsideStepCount == 2)
        guard let office = try graph(Office.Interleaving.makeMachine()),
              let nested = try graph(NestedOffice.Interleaving.makeMachine()),
              let flat = try graph(FlatOffice.Machine.makeMachine()) else { return }
        #expect(office.transitions.count == 5)
        #expect(edges(office) == 4)
        // The office written alone as one model takes a post at any point of its process: each of p = start, finish,
        // finished with s = 1, 2 and (0, start), 7 states. Posts where s < 2: 2 at start, 1 at finish, 1 at finished;
        // start where s > 0: 2; finish: 2; and the step that ends a finished process, which leaves the state as it is,
        // at each of the two finished states: 10 edges. Every state and step of the office is one of the flat model's.
        #expect(flat.transitions.count == 7)
        #expect(edges(flat) == 10)
        #expect(flat.transitions.reduce(0) { sum, entry in sum + entry.value.filter { $0.target == entry.key }.count } == 2)
        // One wall further in, the worker adds no state and no step.
        #expect(nested.transitions.count == 5)
        #expect(edges(nested) == 4)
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

    @Test("The member's process is weakly fair by default in the system, at every depth")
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
        let report = try CheckRequest<Office.Machine>("office",
            checking: [.finishedOnlyWhenDone, .workerFinished], deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted = report.outcome else {
            Issue.record("the office's claims did not hold:\n\(report)")
            return
        }
        let nested = try CheckRequest<NestedOffice.Machine>("nested",
            checking: [.finishedOnlyWhenDone], deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted = nested.outcome else {
            Issue.record("the nested office's claim did not hold:\n\(nested)")
            return
        }
    }

    @Test("A holder's own process compiles and runs, static or instance, touching its member or not")
    func holderHasItsOwnProcess() throws {
        // The hand count for the foreman. A state is (where the foreman stands f, jobs j, where the worker stands w).
        // The foreman's turns are its own steps, not inputs, so they interleave with the worker's:
        //   (a1,0,start) -> (a2,1,start) -> (end,2,start) or (a2,0,finish)
        //   (end,2,start) -> (end,1,finish);  (a2,0,finish) -> (end,1,finish) or (a2,0,finished)
        //   (end,1,finish) -> (end,1,finished);  (a2,0,finished) -> (end,1,finished)
        // 7 states and 8 steps, the same for both spellings of the process.
        guard let foreman = try graph(Foreman.Interleaving.makeMachine()),
              let instance = try graph(InstanceForeman.Interleaving.makeMachine()),
              let tally = try graph(TallyDesk.Interleaving.makeMachine()) else { return }
        #expect(foreman.transitions.count == 7)
        #expect(edges(foreman) == 8)
        #expect(instance.transitions.count == 7)
        #expect(edges(instance) == 8)
        // The tally desk ticks twice and the worker waits for a job that never comes: 3 states, 2 steps.
        #expect(tally.transitions.count == 3)
        #expect(edges(tally) == 2)
    }
}
