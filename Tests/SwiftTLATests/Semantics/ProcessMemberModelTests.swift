@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import SwiftTLACompiler
import Testing
import enum SwiftTLAGateCore.GateRule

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

    /// Each triple (sent, jobs, done) identifies one position of this worker. At start jobs == sent,
    /// after start jobs == sent - 1, and after finish done == 1.
    private func moves<Machine: StateMachine>(
        _ graph: ReachabilityGraph<Machine>, project: (Machine.Identity) throws -> [Int]
    ) throws -> Set<[Int]> {
        var result: Set<[Int]> = []
        for (source, row) in graph.transitions {
            let before = try project(source)
            for edge in row where edge.target != source {
                result.insert(before + (try project(edge.target)))
            }
        }
        return result
    }

    @Test("The office can post before, between and after its worker's turns")
    func processMemberTakesInputsWhenQuiet() throws {
        #expect(Worker._systemInsideStepCount == 2)
        #expect(_CheckedSubject<Office>._systemInsideStepCount == 2)
        #expect(_CheckedSubject<WorkDesk>._systemInsideStepCount == 2)
        #expect(_CheckedSubject<NestedOffice>._systemInsideStepCount == 2)
        guard let office = try graph(_CheckedSubject<Office>(configuredWith: .init())),
              let nested = try graph(_CheckedSubject<NestedOffice>(configuredWith: .init())),
              let flat = try graph(FlatOffice(configuredWith: .init())) else { return }
        // A post is possible from the initial state and from each position with one job sent.
        // Each of start and finish can run with either one or two jobs sent.
        #expect(office.transitions.count == 7)
        #expect(edges(office) == 8)
        #expect(nested.transitions.count == 7)
        #expect(edges(nested) == 8)
        // The flat process also has a terminating self-loop in each of the two finished states.
        #expect(flat.transitions.count == 7)
        #expect(edges(flat) == 10)
        #expect(flat.transitions.reduce(0) { sum, entry in sum + entry.value.filter { $0.target == entry.key }.count } == 2)
        let expected = try moves(flat) { [$0.sent, $0.jobs, $0.done] }
        #expect(expected.count == 8)
        let direct = try moves(office) { snapshot in
            let model = try snapshot._systemModelForStep()
            return [model.dispatcher.sent, model.worker.jobs, model.worker.done]
        }
        let indirect = try moves(nested) { snapshot in
            let model = try snapshot._systemModelForStep()
            return [model.dispatcher.sent, model.desk.worker.jobs, model.desk.worker.done]
        }
        #expect(direct == expected)
        #expect(indirect == expected)
    }

    @Test("A quiet system with finished processes is not stopped, also through nested members")
    func finishedProcessesDoNotStopTheSystem() throws {
        let office = try _CheckedSubject<Office>(configuredWith: .init())
        let nested = try _CheckedSubject<NestedOffice>(configuredWith: .init())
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
        var office = try _CheckedSubject<Office>(configuredWith: .init())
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
        var order = _TurnOrder()
        try order.execution.begin(inDomain: true)
        let run = MachineRun<_CheckedSubject<Office>>()
        var office = try _CheckedSubject<Office>(configuredWith: .init())
        let input = try run.input(.post, to: office)
        try order.execution.commitInput()
        office = input.machine
        var outputs = input.requests
        var picks: [Int] = []
        while let next = try run.take(office, schedule: &order) {
            office = next.taken.machine
            outputs += next.taken.requests
            picks.append(next.number)
            try #require(picks.count < 10, "the office does not become quiet")
        }
        // `start` (step 1), then `finish` (step 2). Nothing leaves the office.
        #expect(picks == [1, 2])
        #expect(outputs.isEmpty)

        // `send(_:)` takes the same steps.
        var sent = try _CheckedSubject<Office>(configuredWith: .init())
        #expect(try sent.send(.post).isEmpty)
        #expect(sent.snapshot == office.snapshot)
        #expect(try sent._systemModel().worker.position == .finished)
        // The second job is held: the process has finished.
        #expect(try sent.send(.post).isEmpty)
        #expect(try sent._systemModel().worker.jobs == 1)
        #expect(sent.snapshot.queues.isEmpty)

        // One wall further in, the run is the same.
        var nested = try _CheckedSubject<NestedOffice>(configuredWith: .init())
        #expect(try nested.send(.post).isEmpty)
        #expect(try nested._systemModel().desk.worker.position == .finished)
    }

    @Test("The member's process is weakly fair by default in the system, at every depth")
    func processFairnessReachesTheSystem() throws {
        let office = try _CheckedSubject<Office>(configuredWith: .init())
        let fairness = try office.fairnessConditions()
        let worker = fairness.filter { $0.name.hasPrefix("worker.") }
        #expect(!worker.isEmpty, "\(fairness.map(\.name))")
        #expect(worker.allSatisfy { !$0.isStrong })
        let start = try #require(try action(named: "worker_start", at: office))
        let finish = try #require(try action(named: "worker_finish", at: office))
        #expect(worker.contains { $0.matches(start) } && worker.contains { $0.matches(finish) })
        #expect(!worker.contains { $0.matches(.post) })

        let nested = try _CheckedSubject<NestedOffice>(configuredWith: .init())
        let inner = try nested.fairnessConditions().filter { $0.name.hasPrefix("desk.worker.") }
        #expect(!inner.isEmpty)
        let nestedStart = try #require(try action(named: "desk_worker_start", at: nested))
        #expect(inner.contains { $0.matches(nestedStart) })
    }

    @Test("A claim of the office reads where the worker's process stands")
    func claimReadsThePosition() throws {
        let report = try CheckRequest<_CheckedSubject<Office>>("office",
            checking: [.finishedOnlyWhenDone, .workerFinished], deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted = report.outcome else {
            Issue.record("the office's claims did not hold:\n\(report)")
            return
        }
        let nested = try CheckRequest<_CheckedSubject<NestedOffice>>("nested",
            checking: [.finishedOnlyWhenDone], deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted = nested.outcome else {
            Issue.record("the nested office's claim did not hold:\n\(nested)")
            return
        }
    }

    /// A holder's own process may run its turns in its body beside an owned member it leaves alone, and may await a
    /// linked member. TLC finds the same states and edges for the export in Tests/GateTests/HolderProcessTLCTests.swift.
    @Test("A holder's own process runs its turns in its body")
    func holderRunsItsOwnProcess() throws {
        guard let own = try graph(_CheckedSubject<HolderImplicitOwnField>(configuredWith: .init())),
              let linked = try graph(_CheckedSubject<HolderLinkedAwait>(configuredWith: .init())) else { return }
        #expect(own.transitions.count == 2 && edges(own) == 1)
        #expect(linked.transitions.count == 5 && edges(linked) == 4)
    }

    /// A holder's own process takes named steps beside an owned member it leaves alone. The hand count: the desk ticks
    /// twice and nothing calls the lamp, (0) -tick-> (1) -tock-> (2, finished): 3 states, 2 steps.
    @Test("A holder's own process takes its @Step turns beside an owned member")
    func holderTakesItsOwnSteps() throws {
        guard let tally = try graph(_CheckedSubject<TallyDesk>(configuredWith: .init())) else { return }
        #expect(tally.transitions.count == 3 && edges(tally) == 2)
    }

    /// A holder's own `@Step` may call an owned member: it runs in place on the whole struct (OwnStepShapeTests holds
    /// the one runtime to TLC's graphs). A process body that calls a member itself is refused at the process, and a
    /// step that sends through a linked member's door at the step: both would run on the own part's machine, which
    /// holds no member.
    @Test("A holder's own process that reaches a member other than from an owned member's @Step is refused", arguments: [
        ("TouchingDesk", "@Process private mutating func run() async throws { assigned += 1; worker.assign() }", "",
         "uses a member of 'TouchingDesk' in its own body"),
        ("SendingDesk", "@Process private static func run() async throws { try await sendOne() }",
         "@Linked var bell = Worker()\n@Step private mutating func sendOne() throws { assigned += 1; try $bell.send(.assign) }",
         "uses a linked member, a door or copies")
    ])
    func holderStepsAreRefused(name: String, process: String, step: String, message: String) {
        let source = """
            @TLAModel
            struct Worker {
                private(set) var jobs = 0
                @Action mutating func assign() { jobs += 1 }
            }

            @TLAModel
            struct \(name) {
                @Owned private(set) var worker = Worker()
                private(set) var assigned = 0
                \(process)
                \(step)
            }
            """
        do {
            _ = try CompiledModel(source: source, declarationNamed: name)
            Issue.record("\(name) compiled")
        } catch {
            #expect(String(describing: error).contains(message), "\(error)")
        }
    }

    /// The own part runs on a struct whose members are at their starts, so own code that reaches a member other than by
    /// name, passing `self` on or calling a method the struct does not declare, is refused where it does so. Each of
    /// these compiled once, and the check and the app both read a lamp that was never toggled, or trapped.
    @Test("Own code of a holder that could reach a member unseen is refused", arguments: [
        ("FreeDesk", "@Step private mutating func t() { if litFree(self) { ticks += 1 } }", GateRule.unknownFunction),
        ("LocalDesk", "@Process private mutating func run() async throws { let me = self; if me.lamp.on { ticks += 1 } }",
         GateRule.selfAsValue),
        ("ParenDesk", "@Step private mutating func t() { (self).lamp.toggle(); ticks += 1 }", GateRule.assignmentTarget),
        ("ExtensionDesk", "@Step private mutating func t() { poke(); ticks += 1 }", GateRule.unknownCall),
        ("ActionDesk", "@Action mutating func press() { if litFree(self) { ticks += 1 } }", GateRule.unknownFunction)
    ])
    func hiddenMemberUseIsRefused(name: String, code: String, rule: GateRule) {
        let process = code.contains("@Step") ? "@Process private static func run() async throws { try await t() }" : ""
        let source = """
            @TLAModel
            struct Lamp {
                private(set) var on = false
                @Action mutating func toggle() { on = !on }
            }

            @TLAModel
            struct \(name) {
                @Owned private(set) var lamp = Lamp()
                private(set) var ticks = 0
                \(process)
                \(code)
            }
            func litFree(_ desk: \(name)) -> Bool { desk.lamp.on }
            extension \(name) { mutating func poke() { lamp.toggle() } }
            """
        // The code is on line 12.
        #expect(targetRefusals(in: source) == [GateRefusal(rule, line: 12)])
    }

    /// A member call changes the model, and a refusal after a write is a compile error in every model (checks before
    /// writes, no undo), so a holder's `try #when` after a member call is refused at the check. A `#oneOf` from a closed
    /// range of literals always has a value, so it may come after the call.
    @Test("A holder's action that says no after calling a member is refused at the check", arguments: [
        ("LateWhen", "@Action mutating func press() throws { lamp.toggle(); try #when(ticks == 0) }", [GateRefusal(.refusalAfterWrite, line: 11)]),
        ("LateChoice", "@Action mutating func press() throws { lamp.toggle(); ticks = try #oneOf(0...1) }", []),
        ("LateInArm", "@Action mutating func press() throws { if ticks == 0 { lamp.toggle(); try #when(ticks == 0) } }",
         [GateRefusal(.refusalAfterWrite, line: 11)]),
        ("AfterArm", "@Action mutating func press() throws { if ticks == 0 { lamp.toggle() }; try #when(ticks == 0) }",
         [GateRefusal(.refusalAfterWrite, line: 11)])
    ])
    func lateRefusalIsRefused(name: String, action: String, refusals: [GateRefusal]) {
        let source = """
            @TLAModel
            struct Lamp {
                private(set) var on = false
                @Action mutating func toggle() { on = !on }
            }

            @TLAModel
            struct \(name) {
                @Owned private(set) var lamp = Lamp()
                private(set) var ticks = 0
                \(action)
            }
            """
        // The action is on line 11.
        #expect(targetRefusals(in: source) == refusals)
    }

    /// The own part's process runs on a machine without the members or their doors, so a step that sends through a
    /// linked member's door used to be left out of it, and the generated code did not compile. It is refused at the step.
    @Test("A holder's process step that sends to a linked member is refused at the step")
    func linkedDoorInStepIsRefused() {
        let source = """
            @TLAModel
            struct Truck {
                @Outputs enum Output: Hashable, Sendable { case arrived }
                private(set) var called = false
                @Action mutating func call() { called = true }
            }

            @TLAModel
            struct Dispatcher {
                @Linked var truck = Truck()
                private(set) var orders = 0
                @Action mutating func order() { orders += 1 }
                @Process private static func run() async throws {
                    while true { try await dispatch() }
                }
                @Step private mutating func dispatch() throws {
                    try #when(orders > 0)
                    orders -= 1
                    try $truck.send(.call)
                }
                @Outputs(of: \\Self.$truck)
                private mutating func truckSaid(_ output: Truck.Output) {}
            }
            """
        do {
            _ = try CompiledModel(source: source, declarationNamed: "Dispatcher")
            Issue.record("Dispatcher compiled")
        } catch {
            #expect(String(describing: error).contains("The process step 'dispatch' uses a linked member, a door or copies of 'Dispatcher'"), "\(error)")
        }
    }
}
