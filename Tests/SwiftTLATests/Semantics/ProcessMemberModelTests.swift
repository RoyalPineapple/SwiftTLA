@testable import SwiftTLA
import Testing

/// A model with a `@Process` is a member of a wired model. Its actions are inputs; the turns of its process are inside
/// steps of the system, numbered after the system's wires and taken only by the system, as a nested model's
/// deliveries are. Its fairness marks reach the system's fairness, and a claim reads where its process stands.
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
        // The hand count. A state is (posted s, jobs waiting on the wire q, jobs the worker holds j, done d, where the
        // process stands p). The dispatcher posts at most twice. Every posted job waits or was delivered; every
        // delivered job is held, or was taken by `start`, which runs once. So j = s - q - t, where t is 1 once the
        // process has left `start`, and d is 1 exactly when the process has finished. A state is fixed by (s, q, p)
        // with j >= 0:
        //   p = start (t = 0):    q in 0...s for s = 0, 1, 2:              1 + 2 + 3 = 6 states
        //   p = finish (t = 1):   q in 0...s - 1 for s = 1, 2:                 1 + 2 = 3 states
        //   p = finished (t = 1): the same:                                    1 + 2 = 3 states
        // 12 states. Transitions:
        //   post, where s < 2: 3 states at start, 1 at finish, 1 at finished:            5
        //   the delivery, where q > 0: (1,1) and (2,1), (2,2) at start, (2,1) at finish
        //   and at finished:                                                             5
        //   start, at start where j = s - q > 0: (1,0), (2,0), (2,1):                    3
        //   finish, at finish:                                                           3
        // 16 transitions. A queue holds at most two jobs, its capacity, so no step waits for room.
        #expect(Worker.Machine._systemInsideStepCount == 2)
        #expect(Office.Interleaving._systemInsideStepCount == 3)
        #expect(WorkDesk.Interleaving._systemInsideStepCount == 2)
        #expect(NestedOffice.Interleaving._systemInsideStepCount == 3)
        guard let office = try graph(Office.Interleaving.makeMachine()),
              let nested = try graph(NestedOffice.Interleaving.makeMachine()),
              let flat = try graph(FlatOffice.Machine.makeMachine()) else { return }
        #expect(office.transitions.count == 12)
        #expect(edges(office) == 16)
        #expect(flat.transitions.count == 12)
        // The model written alone also takes the step that ends a finished process, which leaves the state as it is:
        // one more edge at each of the three finished states. The wired model has no such step.
        #expect(edges(flat) == 19)
        #expect(flat.transitions.reduce(0) { sum, entry in sum + entry.value.filter { $0.target == entry.key }.count } == 3)
        // One wall further in, the worker adds no state and no step.
        #expect(nested.transitions.count == 12)
        #expect(edges(nested) == 16)
    }

    @Test("A turn is an inside step under the member's role, and the member's own steps run it")
    func turnIsAnInsideStep() throws {
        var office = try Office.Interleaving.makeMachine()
        let start = try #require(try action(named: "worker_start", at: office))
        #expect(try !office.isEnabled(start))
        try office.send(.post)
        try office.send(.deliver_dispatcher_job)
        #expect(try office.isEnabled(start))
        try office.send(start)
        let finish = try #require(try action(named: "worker_finish", at: office))
        try office.send(finish)
        let model = try office._systemModel()
        #expect(model.worker.position == .finished)
        #expect(model.worker.done == 1 && model.worker.jobs == 0)
        // A finished process takes no turn. The worker still takes jobs, which it holds.
        #expect(try !office.isEnabled(start) && !office.isEnabled(finish))
        try office.send(.post)
        try office.send(.deliver_dispatcher_job)
        #expect(try office._systemModel().worker.jobs == 1)
    }

    @Test("A running office takes the input, then the delivery and the two turns, round robin, until it is quiet")
    func runDrainsTheTurns() throws {
        var office = try Office.Interleaving.makeMachine()
        var context = CheckingContext(registers: Office.Interleaving.CheckingRegisters())
        var outputs = try office.take(office.steps(checking: &context).filter { $0.action == .post })
        var order = SystemScheduling.firstOrder(count: Office.Interleaving._systemInsideStepCount)
        var picks: [Int] = []
        while true {
            let next = try office.runNext(order: &order, outputs: &outputs)
            guard next != 0 else { break }
            picks.append(next)
            try #require(picks.count < 10, "the office does not become quiet")
        }
        // The delivery (step 1), then `start` (step 2), then `finish` (step 3). Nothing leaves the office.
        #expect(picks == [1, 2, 3])
        #expect(outputs.isEmpty)

        // `run(_:)` takes the same steps.
        var run = try Office.Interleaving.makeMachine()
        #expect(try run.run(.post).isEmpty)
        #expect(run.snapshot == office.snapshot)
        #expect(try run._systemModel().worker.position == .finished)
        // The second job is delivered and held: the process has finished.
        #expect(try run.run(.post).isEmpty)
        #expect(try run._systemModel().worker.jobs == 1)
        #expect(run.snapshot.queues.map(\.count) == [0])

        // One wall further in, the run is the same.
        var nested = try NestedOffice.Interleaving.makeMachine()
        #expect(try nested.run(.post).isEmpty)
        #expect(try nested._systemModel().desk.worker.position == .finished)
    }

    @Test("The member's @Fair process is weakly fair in the system, at every depth")
    func processFairnessReachesTheSystem() throws {
        let office = try Office.Interleaving.makeMachine()
        let fairness = try office.fairnessConditions()
        #expect(fairness.contains { $0.name == "deliver_dispatcher_job" && !$0.isStrong })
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
