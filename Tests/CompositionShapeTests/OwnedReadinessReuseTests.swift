@_spi(Checking) @testable import SwiftTLA
import Testing

struct OwnedReadinessReuseTests {
    private typealias Machine = SystemSnapshot<Polling>
    private typealias Claim = Polling.Property

    private func start(failAt: Int = 2, excluded: Bool = false) throws -> Machine {
        var tree = ReadinessTree()
        tree.arm(failAt: failAt)
        return try Machine._ownedProjection(CountedTree(tree: tree, excluded: excluded), binding: .root)
    }

    private func binding(_ index: Int) -> RecordedChoice {
        .init(taken: [index], sizes: [2], values: [.int(index)], inside: 1)
    }

    private func checkGuestPolls() throws {
        var guest = try ReadinessWitness(configuredWith: .init())
        try guest.step(.arm(failAt: 2))
        var arms: [[Int]] = []
        try guest.visitOutcomes(for: .poll) { event in
            if case .step(let step) = event {
                arms.append(try #require(step.recordedBinding().choice).taken)
            }
            return true
        }
        #expect(arms == [[0], [1]])
    }

    @Test func aMemberCannotDeliverAnEnabledBindingTwice() throws {
        var guest = try ReadinessWitness(configuredWith: .init())
        try guest.step(.arm(failAt: 2))
        let pending = PendingSource(guest, order: .member)
        var arms: [[Int]] = []
        func deliver() throws {
            try pending.visit(for: .poll) { event in
                if case .step(let step) = event {
                    arms.append(try #require(step.recordedBinding().choice).taken)
                }
                return true
            }
        }
        try deliver()
        #expect(arms == [[0], [1]])
        #expect(throws: ReadinessError.bindingAlreadyConsumed) { try deliver() }
        #expect(arms == [[0], [1]])
    }

    @Test func actorAdmissionRejectsASkippedSourceBeforeRecordingIt() throws {
        let machine = try start()
        var evidence = RunEvidence<Machine>(retaining: true)
        #expect(throws: CollectionError.outOfOrderAdmission) {
            try evidence.admitted(machine, as: 1, initial: true)
        }
        try evidence.admitted(machine, as: 0, initial: true)
        #expect(evidence.sources.count == 1)
    }

    @Test func enumeratingAnInputSuppliesItsAdmission() throws {
        let log = Locked<[Bool]>([])
        var root = try start()._systemModelForStep()
        root.admission = log
        let machine = try Machine._ownedProjection(root, binding: .root)
        try machine.visitBindings(machine.row, selected: nil, room: { true }, inputsOnly: true) { _ in true }
        #expect(log.withLock { $0 } == [true])
        // Classifying an operation cannot read its arguments or render a call.
        let rendered = Locked<[Int]>([])
        Polling.$renders.withValue(rendered) {
            #expect(Machine._isInput(3))
            #expect(!Machine._isInput(1))
        }
        #expect(rendered.withLock { $0.isEmpty })
        #expect(log.withLock { $0 } == [true])
        try machine.visitLive(3, inputOnly: true) { _ in true }
        #expect(log.withLock { $0 } == [true, false, true])
        #expect(root.attempts.isEmpty)
    }

    @Test func resumedTurnKeepsBothChoiceReceiptsAndReplayIsIndependent() throws {
        let machine = try start()
        let root = try machine._systemModelForStep()
        let reuse = OwnedReadinessReuse<Polling>()
        func observe() throws -> RecordedChoice {
            let found = try machine.hasOwnedBinding(root, selected: 1, inside: 1, reuse: reuse)
            #expect(found)
            return try #require(root.firstWitness)
        }
        let first = try observe()
        let repeated = try observe()
        #expect(first == repeated)
        #expect(first == binding(0))
        #expect(root.attempts == [1])

        // No room now. The earlier raw success must neither cross this
        // boundary nor be lost when room becomes available below.
        var rejected: [Int] = []
        try machine.visitBindings(.value(root), selected: 1, room: { false }, inside: 1,
                                  inputs: false, reuse: reuse) { event in
            guard case .capacityRejected(let action) = event else {
                Issue.record("A full wire must reject the poll before attempting a choice")
                return false
            }
            rejected.append(action)
            return true
        }
        #expect(rejected == [1])
        #expect(root.attempts == [1])

        var actions: [Int] = []
        var receipts: [RecordedChoice] = []
        try machine.visitBindings(.value(root), selected: nil, room: { true }, reuse: reuse, consuming: true) { event in
            switch event {
            case .attempt(let action): actions.append(action)
            case .step(let step):
                let receipt = try #require(step.recordedBinding().choice)
                receipts.append(receipt)
            case .capacityRejected: Issue.record("No wires in this owner")
            }
            return true
        }
        #expect(actions == [1, 1, 2])
        try #require(receipts.count == 2)
        #expect(receipts[0] == first)
        #expect(receipts[1] == binding(1))
        #expect(root.attempts == [1, 1, 2])

        var replayed: [RecordedChoice] = []
        try withRecordedChoice(receipts[1]) { cursor in
            try machine.visitBindings(.value(root), selected: 1, room: { true }, inside: 1, inputs: false,
                                      resuming: cursor, reuse: reuse) { event in
                if case .step(let step) = event {
                    let receipt = try #require(step.recordedBinding().choice)
                    replayed.append(receipt)
                }
                return true
            }
        }
        #expect(replayed == [receipts[1]])
        #expect(root.attempts == [1, 1, 2, 1])
    }

    @Test("A supplemental move borrows the disarmed source and lends its first poll to the armed target")
    func supplementalActorMove() throws {
        var root = CountedTree(tree: ReadinessTree(), excluded: false)
        root.admission = Locked([])
        let machine = try Machine._ownedProjection(root, binding: .root)
        var evidence = RunEvidence<Machine>()
        let allowed = try evidence.permitted(machine)
        let id = try #require(allowed)
        for _ in 0..<2 {
            let graph = try CheckerRun.actor(from: [id], maximumStates: 2, evidence: &evidence)
            #expect(graph.graph.count == 2 && graph.graph.targets == [2])
            #expect(root.answers == [false, true])
            // Both refused sites on the old state. Both arms and the refused right site on the new state.
            #expect(root.attempts == [1, 2, 1, 1, 2])
            #expect(root.firstWitness == binding(0))
        }
    }

    @Test("A supplemental actor row resumes the state constraint’s exact poll", arguments: [false, true])
    func supplementalActorReadiness(lateFault: Bool) throws {
        var tree = ReadinessTree()
        tree.arm(failAt: lateFault ? 1 : 2)
        var root = CountedTree(tree: tree, excluded: false)
        root.requiresEnabledPoll = true
        let machine = try Machine._ownedProjection(root, binding: .root)
        var evidence = RunEvidence<Machine>()
        let allowed = try evidence.permitted(machine)
        let id = try #require(allowed)
        #expect(root.attempts == [1])
        #expect(root.firstWitness == binding(0))
        do {
            let graph = try CheckerRun.actor(from: [id], maximumStates: 2, evidence: &evidence)
            #expect(!lateFault)
            #expect(graph.graph.count == 1 && graph.graph.targets.isEmpty)
            #expect(root.attempts == [1, 1, 2])
            _ = try CheckerRun.actor(from: [id], maximumStates: 2, evidence: &evidence)
            #expect(root.attempts == [1, 1, 2])
        } catch let failure as MachineActionEvaluationFailure<Int> {
            #expect(lateFault && failure.action == 1)
            guard case .assertionFailed = failure.reason else { throw failure }
            #expect(evidence.incomplete)
            #expect(root.attempts == [1, 1])
        }
        #expect(root.answers == [true])
    }

    @Test("A sampled network checks only missing bindings for delayed idle", arguments: [1, 55], [false, true])
    func sampledNetworkReadiness(seed: Int, nested: Bool) throws {
        let child = try start()
        let root = try child._systemModelForStep()
        let parts = [SystemMemberState(child)]
        let owner = SystemSnapshot<LinkedPolling>(configuration: child.settings,
                                                   owner: NetworkOwner(SerialSites(parts)))
        if nested {
            let sites = [SystemMemberState(owner)]
            let enclosing = SystemSnapshot<NestedPolling<LinkedPolling>>(configuration: child.settings,
                                                                          owner: NetworkOwner(SerialSites(sites)))
            try checkSampledNetwork(enclosing, root: root, seed: seed)
        } else {
            try checkSampledNetwork(owner, root: root, seed: seed)
        }
    }

    private func checkSampledNetwork<Spec: PollingNetwork>(_ owner: SystemSnapshot<Spec>, root: CountedTree, seed: Int) throws {
        var random = SeededRandom(seed: UInt64(seed))
        var expected = random
        _ = Int.random(in: 0..<1, using: &expected)
        let order = [1, 2].shuffled(using: &expected)
        _ = Int.random(in: 0..<1, using: &expected)

        let result = try MachineSimulator.run(initialMachines: [owner], maximumDepth: 1,
            checking: .init(properties: [.networkReadiness], checkDeadlock: true), using: &random)
        guard case .inconclusive(let trace, .maximumDepth) = result else {
            Issue.record("The member poll is an explicit self-loop in its enclosing network")
            return
        }
        #expect(trace.count == 2 && trace.last?.action == 1 && trace.last?.state == owner.snapshot)
        // The right refusal may precede the draw or still be owed to the idle getter.
        #expect(root.attempts == order.flatMap { $0 == 1 ? [1, 1] : [2] })
        #expect(root.firstWitness == binding(0))
        #expect(random.state == expected.state)
    }

    @Test("Silent polls prevent sampled deadlock without adding a draw", arguments: [1, 55])
    func sampledSilentPolls(seed: Int) throws {
        let initial = try start()
        let root = try initial._systemModelForStep()
        try #require(try initial._hasUnfinishedProcess)
        var random = SeededRandom(seed: UInt64(seed))
        var expected = random
        _ = Int.random(in: 0..<1, using: &expected)
        let order = [1, 2].shuffled(using: &expected)

        let result = try MachineSimulator.run(initialMachines: [initial], maximumDepth: 1,
            checking: .init(properties: [], checkDeadlock: true), using: &random)
        guard case .inconclusive(let trace, .deadEnd) = result else {
            Issue.record("Both polls succeeded without offering a visible move")
            return
        }
        #expect(trace.count == 1 && trace.first?.state == initial.snapshot)
        #expect(root.attempts == order.flatMap { $0 == 1 ? [1, 1] : [2] })
        #expect(root.firstWitness == binding(0))
        #expect(random.state == expected.state)
    }

    @Test("Delayed sampled claims share silent successes and refusals from the selected visit", arguments: [1, 55])
    func sampledTemporalReadiness(seed: Int) throws {
        let initial = try start()
        let root = try initial._systemModelForStep()
        var random = SeededRandom(seed: UInt64(seed))
        var expected = random
        _ = Int.random(in: 0..<1, using: &expected)
        let order = [1, 2].shuffled(using: &expected)

        let result = try MachineSimulator.run(initialMachines: [initial], maximumDepth: 1,
            checking: .init(properties: [.enabledOnly, .nestedReadiness], checkDeadlock: true), using: &random)
        guard case .inconclusive(let trace, .deadEnd) = result else {
            Issue.record("Both predicates hold here, but the sample cannot prove them")
            return
        }
        #expect(trace.count == 1 && trace.first?.state == initial.snapshot)
        #expect(root.answers == [true, true, false, true, true, false])
        #expect(root.attempts == order.flatMap { $0 == 1 ? [1, 1] : [2] })
        #expect(root.firstWitness == binding(0))
        #expect(random.state == expected.state)
    }

    @Test("Only the first sampled trace resumes the selected start’s readiness", arguments: [1, 55])
    func sampledReadiness(seed: Int) throws {
        for property in [Claim.twice, .disabled, .observed] {
            let initial = try start()
            let root = try initial._systemModelForStep()
            var random = SeededRandom(seed: UInt64(seed))
            var expected = random
            func draw() -> [Int] {
                _ = Int.random(in: 0..<1, using: &expected)
                return [1, 2].shuffled(using: &expected).flatMap { $0 == 1 ? [1, 1] : [2] }
            }
            let first = draw()
            let next = draw()
            let result = try MachineSimulator.run(initialMachines: [initial], maximumDepth: 1, traceCount: 2,
                checking: .init(properties: [property], checkDeadlock: true), using: &random)
            guard case .inconclusive(let trace, .deadEnd) = result else {
                Issue.record("The second trace must observe its own silent successes")
                return
            }
            #expect(trace.count == 1 && trace.first?.state == initial.snapshot)
            switch property {
            case .twice:
                #expect(root.answers == [true, true])
                let resumed = first.first == 1 ? [1, 1, 2] : [1, 2, 1]
                #expect(root.attempts == resumed + next)
            case .disabled:
                #expect(root.answers == [false, false])
                #expect(root.attempts == [2, 1, 1] + next)
            case .observed:
                #expect(root.answers == [true, true, false])
                #expect(root.attempts == [1, 1, 2] + next)
            default:
                Issue.record("Unexpected readiness predicate")
            }
            #expect(root.firstWitness == binding(0))
            #expect(random.state == expected.state)
        }
    }

    @Test("Sampling resumes a partial readiness witness before reporting the next choice’s fault")
    func sampledReadinessFault() throws {
        let initial = try start(failAt: 1)
        let root = try initial._systemModelForStep()
        var random = SeededRandom(seed: 55)
        do {
            _ = try MachineSimulator.run(initialMachines: [initial], maximumDepth: 1, traceCount: 2,
                checking: .init(properties: [.twice], checkDeadlock: true), using: &random)
            Issue.record("The second physical poll must fail")
        } catch NativeMachineEvaluationError.assertionFailed {
            #expect(root.answers == [true, true])
            #expect(root.attempts.filter { $0 == 1 } == [1, 1])
            #expect(root.attempts.last == 1)
            #expect(root.firstWitness == binding(0))
        }
    }

    @Test("Rendering a repeated poll reads each receipt without taking a turn or querying readiness")
    func renderCollectedPolls() throws {
        let machine = try start()
        let root = try machine._systemModelForStep()
        var steps: [MachineStep<Machine>] = []
        try machine.visitBindings(.value(root), selected: 1, room: { true }, inside: 1, inputs: false) { event in
            if case .step(let step) = event { steps.append(step) }
            return true
        }
        try #require(steps.count == 2)
        try #require(root.attempts == [1, 1])
        let source = machine.snapshot
        for index in [1, 0, 1] {
            let step = steps[index]
            let target = step.successor.snapshot
            #expect(target == source)
            #expect(try machine._recordedTurn(step.action, from: source, to: target) == nil)
            let turn = try #require(try machine._recordedTurn(step.action, from: source, to: target, receipt: step.receipt))
            #expect(turn.choice == binding(index))
            #expect(turn.inside == 1)
            #expect(turn.call == FormalActionCall(name: "poll", arguments: [.int(1)]))
        }
        let stutter = try #require(try machine._recordedTurn(nil, from: source, to: source))
        #expect(stutter.call == nil && stutter.choice == nil && stutter.inside == nil)
        #expect(root.attempts == [1, 1])
        #expect(root.answers.isEmpty)
    }

    @Test("The reduction admits a queried input once and retains its exact refusal")
    func reductionRowUsesObservedInput() throws {
        let log = Locked<[Bool]>([])
        var root = try start()._systemModelForStep()
        root.admission = log
        let machine = try Machine._ownedProjection(root, binding: .root)
        let state = SystemMemberState(machine)
        let node = LinkedNode(path: "", index: 0, starts: [state], route: nil, copies: false, bounds: [:],
                              selection: [], children: [], reason: nil) { value, _, query in
            let subject = try value.machine(as: Machine.self)
            let model = try subject._systemModelForStep()
            _ = try model.enabled(3, reading: query)
            _ = try model.enabled(3, reading: query)
            return LinkedObservation(refused: [], failed: [], reached: [], idle: try subject.isIdle(reading: query))
        }
        var names: [FormalActionCall: Int] = [:]
        let row = try memberRow(state, node: node, as: Machine.self, names: &names) { label, _ in
            guard case .inside(1, _) = label.move else { throw LinkedPlanError.invalid }
            return .init(label: label, target: 0)
        }
        let call = FormalActionCall(name: "tryInput", arguments: [])
        #expect(names == [call: 3])
        #expect(row.observation.refused == [call])
        #expect(log.withLock { $0 } == [true])
        #expect(root.answers == [false, false])
        #expect(row.edges.count == 2 && root.attempts == [1, 1, 2])
    }

    @Test("The linked reduction row consumes the two polls observed by its idle read")
    func reductionRowUsesObservedTurns() throws {
        typealias Owner = SystemSnapshot<LinkedPolling>
        let child = try start()
        let root = try child._systemModelForStep()
        let parts = [SystemMemberState(child)]
        let owner = Owner(configuration: child.settings,
                          owner: NetworkOwner(SerialSites(parts)))
        let state = SystemMemberState(owner)
        let node = LinkedNode(path: "", index: 0, starts: [state], route: nil, copies: false, bounds: [:],
                              selection: [], children: [], reason: nil) { value, _, query in
            let machine = try value.machine(as: Owner.self)
            return LinkedObservation(refused: [], failed: [], reached: [], idle: try machine.isIdle(reading: query))
        }
        let call = try owner.formalCall(for: 1)
        var names: [FormalActionCall: Int] = [:]
        let row = try memberRow(state, node: node, as: Owner.self, names: &names) { label, next in
            #expect(next == state)
            #expect(label.move == .inside(1, call))
            try checkGuestPolls()
            return .init(label: label, target: 0)
        }
        #expect(!row.observation.idle && row.edges.count == 2)
        #expect(row.edges.map(\.target) == [0, 0])
        #expect(root.firstWitness == binding(0))
        #expect(root.attempts == [1, 1, 2])
    }

    @Test("A passive idle receipt neither probes ahead of a stop nor repeats the completed bindings",
          arguments: [false, true])
    func passiveLinkedIdle(stopping: Bool) throws {
        typealias Owner = SystemSnapshot<LinkedPolling>
        let child = try start(failAt: stopping ? 1 : 2)
        let root = try child._systemModelForStep()
        let parts = [SystemMemberState(child)]
        let owner = Owner(configuration: child.settings,
                          owner: NetworkOwner(SerialSites(parts)))
        let source = PendingSource(owner)
        let capture = try #require(source.linkedIdle)
        capture.requestIdle()
        #expect(root.attempts.isEmpty)
        var yielded = 0
        try source.visit { event in
            guard case .step = event else { return true }
            yielded += 1
            return !stopping
        }
        #expect(yielded == (stopping ? 1 : 2))
        #expect(root.attempts == (stopping ? [1] : [1, 1, 2]))
        #expect(capture.observedIdle == (stopping ? nil : false))
    }

    @Test("An outer network borrows every refused turn of its nested worker", arguments: [false, true])
    func refusedNestedPolls(readBeforeExpansion: Bool) throws {
        let root = CountedTree(tree: ReadinessTree(), excluded: false)
        let child = try Machine._ownedProjection(root, binding: .root)
        let worker = [SystemMemberState(child)]
        let network = SystemSnapshot<LinkedPolling>(configuration: child.settings,
                                                   owner: NetworkOwner(SerialSites(worker)))
        let sites = [SystemMemberState(network)]
        let owner = SystemSnapshot<NestedPolling<LinkedPolling>>(configuration: child.settings,
                                                 owner: NetworkOwner(SerialSites(sites)))
        let source = PendingSource(owner, observingIdle: true)
        #expect(root.attempts.isEmpty)
        if readBeforeExpansion {
            let idle = try owner.isIdle(reading: source.query)
            #expect(idle)
            #expect(root.attempts == [1, 2])
        }
        var attempts: [Int] = []
        try source.visit { event in
            guard case .attempt(let site) = event else {
                Issue.record("Both disarmed poll sites must refuse")
                return false
            }
            attempts.append(site)
            return true
        }
        #expect(attempts == [1, 2])
        #expect(source.linkedIdle?.observedIdle == true)
        #expect(root.attempts == [1, 2])
    }

    enum FrontCase: CaseIterable, Sendable { case both, stopped, lateFault, refused }

    private func queuedOwner<Spec: BellNetwork>(_: Spec.Type = QueuedPolling.self,
                                                 receive: @escaping @Sendable (ChoiceScript?) throws -> Void) -> SystemSnapshot<Spec> {
        let bell = StartingBell()
        var output = Mailbox<Driver<StartingBell>.Publication>(capacity: 1)
        output.append(.event(.rang))
        let driver = Driver(receiver: bell, inbox: .init(capacity: 0), outbox: output, offers: [], tickets: [])
        let parts = [SystemMemberState(bell, driver: driver)]
        var model = SerialSites(parts)
        model.receive = receive
        return SystemSnapshot<Spec>(configuration: .init(value: EmptyModelConfiguration()),
                                    owner: NetworkOwner(model))
    }

    @Test("A supplemental delivery reads idle after expansion without running the receiver again", arguments: [false, true])
    func supplementalDeliveryIdle(readBeforeExpansion: Bool) throws {
        let calls = Locked<[Int]>([])
        let owner = queuedOwner(DrainingPolling.self) { script in
            let arm = try _oneOf(0...1, choices: script)
            calls.withLock { $0.append(arm) }
        }
        let source = PendingSource(owner)
        if readBeforeExpansion {
            #expect(try !owner.isIdle(reading: source.query))
        }
        #expect(calls.withLock { $0 } == (readBeforeExpansion ? [0, 1] : []))
        var evidence = RunEvidence<SystemSnapshot<DrainingPolling>>()
        evidence.checked(source, holds: true, initial: true)
        let allowed = try evidence.permitted(owner)
        let id = try #require(allowed)
        let graph = try CheckerRun.actor(from: [id], maximumStates: 2, evidence: &evidence)
        #expect(graph.graph.count == 2 && graph.graph.targets == [2, 2])
        #expect(calls.withLock { $0 } == [0, 1])
    }

    @Test("A linked move reads both endpoints while draining the source exactly once", arguments: [false, true])
    func pairedLinkedIdle(stopping: Bool) throws {
        let calls = Locked<[Int]>([])
        let owner = queuedOwner { script in
            let arm = try _oneOf(0...1, choices: script)
            calls.withLock { $0.append(arm) }
        }
        let source = PendingSource(owner, observingIdle: true)
        let before = try owner.isIdle(reading: source.query)
        #expect(!before)
        #expect(calls.withLock { $0 } == [0, 1])
        var choices: [RecordedChoice] = []
        try source.visit { event in
            guard case .step(let step) = event else { return true }
            let target = PendingSource(step.successor, observingIdle: true)
            let query = target.query(from: source)
            #expect(try step.successor.isIdle(reading: query))
            #expect(try !owner.isIdle(reading: query))
            #expect(source.linkedIdle?.observedIdle == nil)
            #expect(calls.withLock { $0 } == [0, 1])
            choices.append(try #require(step.recordedBinding().choice))
            return !stopping
        }
        #expect(choices == (stopping ? [binding(0)] : [binding(0), binding(1)]))
        #expect(source.linkedIdle?.observedIdle == (stopping ? nil : false))
        #expect(calls.withLock { $0 } == [0, 1])
    }

    @Test("A blocked front resumes at the next choice only if expansion continues", arguments: [false, true])
    func queuedRejection(stopping: Bool) throws {
        let calls = Locked<[RecordedChoice]>([])
        let owner = queuedOwner { script in
            let arm = try _oneOf(0...1, choices: script)
            let choice = try #require(script?.recorded(inside: 1))
            calls.withLock { $0.append(choice) }
            if arm == 0 { throw Refusal.outboxFull(1) }
        }
        let source = PendingSource(owner)
        // The delivery stops on arm zero. The separate acceptance check
        // reaches arm one. Reading the same claim again owes neither call.
        let probed = [binding(0), binding(0), binding(1)]
        for _ in 0..<2 {
            let failures = try owner.violatedInvariants(checking: [.field], atLevel: 1, reading: source.query)
            #expect(failures.isEmpty)
            #expect(calls.withLock { $0 } == probed)
        }
        var rejected: [Int] = []
        var choices: [RecordedChoice] = []
        try source.visit { event in
            switch event {
            case .attempt: return true
            case .capacityRejected(let action):
                #expect(choices.isEmpty && calls.withLock { $0 } == probed)
                rejected.append(action)
            case .step(let step):
                #expect(step.action == 1 && rejected == [1])
                #expect(step.successor.snapshot.physicalQueues.map(\.count) == [0])
                choices.append(try #require(step.recordedBinding().choice))
            }
            return !stopping
        }
        #expect(rejected == [1])
        #expect(choices == (stopping ? [] : [binding(1)]))
        #expect(calls.withLock { $0 } == (stopping ? probed : probed + [binding(1)]))
    }

    @Test("A failing excluded sample reports the exact queued handler without asking its siblings again")
    func sampledHandler() throws {
        let calls = Locked<[Int]>([])
        let owner = queuedOwner { script in
            let arm = try _oneOf(0...2, choices: script)
            calls.withLock { $0.append(arm) }
            guard arm > 0 else { throw Refusal(reason: "arm refused") }
        }
        var random = SeededRandom(seed: 55)
        let result = try MachineSimulator.run(initialMachines: [owner], maximumDepth: 1,
            checking: .init(properties: [.observed], checkDeadlock: false), using: &random)
        guard case .counterexample(let witness) = result else {
            Issue.record("The first delivery violates stillQueued before the action constraint can exclude it")
            return
        }
        #expect(witness.violations == [.invariant(.observed)])
        let path = try #require(witness.sampledTrace)
        try #require(path.count == 2)
        let step = path[1]
        #expect(step.action == 1 && step.inside == 1 && step.ordinal == 1)
        let receipt = try #require(witness.turnReceipts[1])
        let script = RecordedChoice(taken: [1], sizes: [3], values: [.int(1)], inside: 1)
        #expect(receipt.choice == script)
        let turn = try #require(try owner._recordedTurn(step.action, from: path[0].state, to: step.state, receipt: receipt))
        #expect(turn.choice == script)
        #expect(turn.events.moves.map(\.action) == ["receive"])
        #expect(turn.events.delivered.map(\.effect) == ["rang"])
        #expect(turn.events.moves.first?.output == turn.events.delivered.first)
        #expect(calls.withLock { $0 } == [0, 1])
        var subject = owner
        try subject.replay(afterStart: [turn])
        try subject.validateFinding(.observed, after: 1)
        #expect(subject.snapshot == step.state)
        #expect(calls.withLock { $0 } == [0, 1, 1])
    }

    @Test("A queued handler keeps its first successful arm for expansion", arguments: FrontCase.allCases)
    func queuedHandler(_ mode: FrontCase) throws {
        let calls = Locked<[Int]>([])
        let owner = queuedOwner { script in
            let arm = try _oneOf(0...2, choices: script)
            calls.withLock { $0.append(arm) }
            guard arm > 0 && mode != .refused else { throw Refusal(reason: "arm refused") }
            if arm == 2 && mode != .both { throw NativeMachineEvaluationError.divisionByZero }
        }
        let source = PendingSource(owner)
        func render(_ from: SystemSnapshot<QueuedPolling>, _ to: SystemSnapshot<QueuedPolling>, receipt: TurnReceipt?, choice: RecordedChoice) throws {
            let turn = try #require(try owner._recordedTurn(1, from: from, to: to, receipt: receipt))
            #expect(turn.choice == choice)
            let handlers = turn.events.moves.filter { $0.kind == .handler }
            #expect(handlers.map(\.action) == ["receive"])
            #expect(turn.events.delivered.map(\.effect) == ["rang"])
            #expect(turn.events.delivered.first?.sender == "bell")
            #expect(handlers.first?.output == turn.events.delivered.first)
        }
        for _ in 0..<2 {
            let failures = try owner.violatedInvariants(checking: [.field], atLevel: 1, reading: source.query)
            #expect(failures == (mode == .refused ? [.field] : []))
            #expect(calls.withLock { $0 } == (mode == .refused ? [0, 1, 2] : [0, 1]))
        }
        var receipts: [RecordedChoice] = []
        var steps: [MachineStep<SystemSnapshot<QueuedPolling>>] = []
        do {
            try source.visit { event in
                guard case .step(let step) = event else { return true }
                #expect(step.action == 1 && step.inside == 1)
                #expect(step.successor.snapshot.physicalQueues.map(\.count) == [0])
                #expect(step.receipt?.taken.map(\.method) == ["receive"])
                steps.append(step)
                receipts.append(try #require(step.recordedBinding().choice))
                return mode != .stopped
            }
            #expect(mode != .lateFault)
        } catch let failure as MachineActionEvaluationFailure<Int> {
            #expect(mode == .lateFault && failure.action == 1 && failure.reason == .divisionByZero)
        }
        let accepted: [Int] = mode == .refused ? [] : mode == .both ? [1, 2] : [1]
        #expect(receipts == accepted.map { RecordedChoice(taken: [$0], sizes: [3], values: [.int($0)], inside: 1) })
        #expect(calls.withLock { $0 } == (mode == .stopped ? [0, 1] : [0, 1, 2]))
        if mode == .both {
            try #require(steps.count == 2)
            #expect(steps[0].successor.snapshot == steps[1].successor.snapshot)
            for index in [1, 0, 1] {
                let step = steps[index]
                try render(owner.snapshot, step.successor.snapshot, receipt: step.receipt, choice: receipts[index])
            }
            #expect(calls.withLock { $0 } == [0, 1, 2])
            // A missing script must fail before even the first refused arm.
            let initial = try #require(try owner._recordedTurn(nil, from: nil, to: owner.snapshot))
            var missing = try #require(try owner._recordedTurn(1, from: owner.snapshot,
                to: steps[1].successor.snapshot, receipt: steps[1].receipt))
            missing.choice = nil
            var subject = try SystemSnapshot<QueuedPolling>.replayStart(in: [owner], matching: initial)
            do {
                try subject.replay(afterStart: [missing])
                Issue.record("Accepted a delivery without a script")
            } catch CounterexampleReplayError.turnMismatch(let index) {
                #expect(index == 1)
            }
            #expect(subject.snapshot == owner.snapshot)
            #expect(calls.withLock { $0 } == [0, 1, 2])
            for receipt in receipts.reversed() {
                try owner.replayOccurrence(1, choice: receipt) { step in
                    #expect(step.receipt?.choice == receipt)
                    return true
                }
            }
            #expect(calls.withLock { $0 } == [0, 1, 2, 2, 1])
        }

        guard mode == .both else { return }
        calls.withLock { $0.removeAll() }
        let report = try owner.checkReport(properties: [.observed], checkDeadlock: false, maximumStates: 2)
        guard case .counterexample(let witness) = report.outcome else {
            Issue.record("The excluded handler must still refute the queued-message invariant")
            return
        }
        #expect(witness.violations == [.invariant(.observed)])
        #expect(witness.admission == .excludedByActionConstraint)
        try #require(witness.trace.count == 2)
        #expect(witness.trace[0].state == owner.snapshot)
        #expect(witness.trace[1].action == 1)
        #expect(witness.trace[1].state.physicalQueues.map(\.count) == [0])
        #expect(calls.withLock { $0 } == [0, 1])
        let receipt = try #require(witness.turnReceipts[1])
        let choice = RecordedChoice(taken: [1], sizes: [3], values: [.int(1)], inside: 1)
        try render(witness.trace[0].state, witness.trace[1].state, receipt: receipt, choice: choice)
        #expect(calls.withLock { $0 } == [0, 1])
    }

    @Test("An exhaustive linked idle query supplies the actual ordered choices to expansion")
    func expandLinkedPolls() throws {
        typealias Owner = SystemSnapshot<LinkedPolling>
        let child = try start()
        let root = try child._systemModelForStep()
        let parts = [SystemMemberState(child)]
        let owner = Owner(configuration: child.settings,
                          owner: NetworkOwner(SerialSites(parts)))
        let source = PendingSource(owner)
        let capture = try #require(source.linkedIdle)
        capture.requestIdle()
        #expect(root.attempts.isEmpty && capture.observedIdle == nil)
        for _ in 0..<2 {
            let idle = try owner.isIdle(reading: source.query)
            #expect(!idle)
            #expect(root.attempts == [1, 1, 2])
        }
        var yields: [RecordedChoice] = []
        try source.visit { event in
            if case .step(let step) = event {
                #expect(step.action == 1 && step.successor.snapshot == owner.snapshot)
                try checkGuestPolls()
                let script = try #require(step.recordedBinding().choice)
                #expect(step.receipt?.nested[0]?.choice == binding(yields.count))
                yields.append(script)
            }
            return true
        }
        #expect(yields == [binding(0), binding(1)])
        #expect(root.attempts == [1, 1, 2])
        #expect(capture.observedIdle == false)
        // A different concrete frontier cannot borrow the previous one's observations.
        let next = PendingSource(owner)
        try next.visit { event in
            if case .step = event { return false }
            return true
        }
        #expect(root.attempts == [1, 1, 2, 1])
    }

    @Test("Reading a mixed owner projects each owned poll and copy without executing it again", arguments: [false, true])
    func mixedChildIdle(afterExpansion: Bool) throws {
        typealias Owner = SystemSnapshot<MixedPolling>
        let single = try start(), armed = try start()
        let root = try single._systemModelForStep(), active = try armed._systemModelForStep()
        let quiet = CountedTree(tree: ReadinessTree(), excluded: false)
        let inactive = try Machine._ownedProjection(quiet, binding: .root)
        let parts = [SystemMemberState(single), SystemMemberState(copies: [
            .init(number: 1, machine: inactive), .init(number: 3, machine: armed)
        ]), SystemMemberState(StartingBell())]
        let machine = Owner(configuration: single.settings,
                            owner: NetworkOwner(SerialSites(parts)))
        let pending = PendingSource(machine, observingIdle: true)
        let model: SerialSites
        if afterExpansion {
            try pending.visit { _ in true }
            let readiness = try #require(pending.completedIdle)
            let row = CompletedRow<Owner>(source: .init(snapshot: machine.snapshot, actions: [], omitted: [],
                                          readiness: readiness), destination: nil)
            model = try machine._systemModel(reading: .init(binding: .owned(row)))
        } else {
            model = try machine._systemModel(reading: pending.query)
            try pending.visit { _ in true }
        }
        #expect(model.observedIdle == false)
        #expect(root.answers == [false, false, true])
        #expect(active.answers == [false, false, true])
        #expect(quiet.answers == [true, true, true])
        #expect(root.attempts == [1, 1, 2])
        #expect(active.attempts == [1, 1, 2])
        #expect(quiet.attempts == [1, 2])
    }

    @Test("A copied roster reuses every completed nested poll, including a refused site")
    func copiedPolls() throws {
        typealias Owner = SystemSnapshot<CopiedPolling>
        let first = try start(), last = try start()
        let left = try first._systemModelForStep(), right = try last._systemModelForStep()
        func family(_ copies: [SystemMemberCopy]) -> Owner {
            let parts = [SystemMemberState(copies: copies)]
            return Owner(configuration: first.settings,
                         owner: NetworkOwner(SerialSites(parts)))
        }
        #expect(try family([]).isIdle)
        let owner = family([.init(number: 1, machine: first), .init(number: 3, machine: last)])
        let source = PendingSource(owner)
        let idle = try owner.isIdle(reading: source.query)
        #expect(!idle)
        #expect(left.attempts == [1, 1, 2])
        #expect(right.attempts == [1, 1, 2])
        var actions: [Int] = []
        try source.visit { event in
            if case .step(let step) = event { actions.append(step.action) }
            return true
        }
        #expect(actions == [11, 11, 31, 31])
        #expect(left.attempts == [1, 1, 2])
        #expect(right.attempts == [1, 1, 2])

        // A live read can decide after one silent witness. It does not
        // supply a complete row to a subsequent exhaustive check.
        _ = try owner._liveState
        #expect(left.attempts == [1, 1, 2, 1])
        #expect(right.attempts == [1, 1, 2])
        #expect(try !owner.isIdle)
        #expect(left.attempts == [1, 1, 2, 1, 1, 1, 2])
        #expect(right.attempts == [1, 1, 2, 1, 1, 2])
    }

    @Test("A room denial leaves only the blocked copy's missing local poll to inspect", arguments: [false, true])
    func partiallyBlockedCopies(firstArmed: Bool) throws {
        typealias Owner = SystemSnapshot<CopiedPolling>
        let quiet = CountedTree(tree: ReadinessTree(), excluded: false)
        let first = try firstArmed ? start() : Machine._ownedProjection(quiet, binding: .root)
        let last = try start()
        let left = try first._systemModelForStep(), right = try last._systemModelForStep()
        let parts = [SystemMemberState(copies: [.init(number: 1, machine: first), .init(number: 3, machine: last)])]
        let owner = Owner(configuration: first.settings,
                          owner: NetworkOwner(SerialSites(parts)))
        let models = owner.models
        let shape = owner.shape(for: models.members)
        var readiness = Owner.RowReadiness(models)
        var offers = 0, rejected: [Int] = [], actions: [Int] = []
        try owner.visitBindings(.linked(models, shape), selected: nil, room: {
            offers += 1
            return offers != 3
        }, inputs: false, resuming: .readiness, qualified: true, inspected: { readiness.inspect($0, $1, $2) }) { event in
            readiness.observe(event)
            switch event {
            case .attempt: break
            case .capacityRejected(let action): rejected.append(action)
            case .step(let step): actions.append(step.action)
            }
            return true
        }
        #expect(offers == 4 && rejected == [31])
        #expect(actions == (firstArmed ? [11, 11] : []))
        let known = firstArmed ? [1, 1, 2] : [1, 2]
        #expect(left.attempts == known)
        #expect(right.attempts == [2])
        #expect(try !readiness.complete(models, on: shape).isIdle)
        #expect(left.attempts == known)
        #expect(right.attempts == (firstArmed ? [2] : [2, 1, 1]))
    }

    @Test("An enabledness filter and a lifted invariant borrow the same poll from each sparse copy")
    func copiedClaimReads() throws {
        func worker() throws -> Machine {
            var root = try start()._systemModelForStep()
            root.requiresEnabledPoll = true
            return try Machine._ownedProjection(root, binding: .root)
        }
        let first = try worker(), last = try worker()
        let left = try first._systemModelForStep(), right = try last._systemModelForStep()
        let parts = [SystemMemberState(copies: [.init(number: 1, machine: first), .init(number: 3, machine: last)])]
        let owner = SystemSnapshot<CopiedPolling>(configuration: first.settings,
                                                owner: NetworkOwner(SerialSites(parts)))
        let source = PendingSource(owner)
        try #require(try owner.satisfiesStateConstraint(reading: source.query))
        #expect(try owner.violatedInvariants(checking: [.twice], atLevel: 1, reading: source.query).isEmpty)
        for root in [left, right] {
            #expect(root.answers == [true, true, true])
            #expect(root.attempts == [1])
        }
        var actions: [Int] = []
        try source.visit { event in
            if case .step(let step) = event { actions.append(step.action) }
            return true
        }
        #expect(actions == [11, 11, 31, 31])
        #expect(left.attempts == [1, 1, 2])
        #expect(right.attempts == [1, 1, 2])
    }

    @Test("Action-scoped demand keeps copied polls separate when slots are drawn in reverse order")
    func sampledCopiedPolls() throws {
        typealias Owner = SystemSnapshot<CopiedPolling>
        let first = try start(), last = try start()
        let left = try first._systemModelForStep(), right = try last._systemModelForStep()
        let parts = [SystemMemberState(copies: [.init(number: 1, machine: first), .init(number: 3, machine: last)])]
        let owner = Owner(configuration: first.settings,
                          owner: NetworkOwner(SerialSites(parts)))
        let source = PendingSource(owner, order: .sampled)
        var actions: [Int] = []
        var secondCopy: [RecordedChoice] = []
        try #require(try !owner.isIdle(reading: source.query))
        for action in [32, 31, 12, 11] {
            let found = try owner.visitOccurrences(for: action, resuming: source.cursor) { step in
                if action == 31 { secondCopy.append(try #require(step.recordedBinding().choice)) }
                actions.append(step.action)
                return true
            }
            #expect(found == (action == 31 || action == 11))
        }
        #expect(actions == [31, 31, 11, 11])
        #expect(left.attempts == [1, 1, 2])
        #expect(right.attempts == [1, 1, 2])

        // Global site 3 is local site 1 on the second copy. The first
        // copy has identical arms but cannot satisfy this occurrence.
        try #require(secondCopy.map(\.taken) == [[0], [1]])
        #expect(secondCopy.allSatisfy { $0.inside == 3 })
        let script = secondCopy[1]
        #expect(throws: RecordedChoiceError.mismatch) {
            try owner.replayOccurrence(11, choice: script) { _ in
                Issue.record("Wrong copy delivered")
                return false
            }
        }
        try owner.replayOccurrence(31, choice: script) { step in
            #expect(step.receipt?.choice == script)
            #expect(step.receipt?.nested[0]?.choice == binding(1))
            return true
        }
        #expect(left.attempts == [1, 1, 2])
        #expect(right.attempts == [1, 1, 2, 1])
    }

    @Test("A linked report projects each member once and never retries a disabled site")
    func renderLinkedPolls() throws {
        typealias Owner = SystemSnapshot<LinkedPolling>
        let child = try start()
        let root = try child._systemModelForStep()
        let parts = [SystemMemberState(child)]
        let owner = Owner(configuration: child.settings,
                          owner: NetworkOwner(SerialSites(parts)))
        var steps: [MachineStep<Owner>] = []
        for site in [1, 2] {
            try owner._visitSystemInside(site, for: site, resuming: nil, services: nil, room: { true }) { event in
                if case .step(let step) = event { steps.append(step) }
                return true
            }
        }
        try #require(steps.map(\.action) == [1, 1])
        try #require(root.attempts == [1, 1, 2])
        let source = owner.snapshot
        #expect(try owner._recordedTurn(2, from: source, to: source) == nil)
        for index in [1, 0, 1] {
            let step = steps[index]
            let receipt = try #require(step.receipt)
            let projections = Locked(0)
            let recorded = try Polling.$projections.withValue(projections) {
                try owner._recordedTurn(step.action, from: source, to: step.successor.snapshot, receipt: receipt)
            }
            let turn = try #require(recorded)
            #expect(turn.call == FormalActionCall(name: "worker_poll", arguments: [.int(1)]))
            #expect(receipt.nested[0]?.choice == binding(index))
            #expect(projections.withLock { $0 } == 1)
        }
        #expect(root.attempts == [1, 1, 2])
        #expect(root.answers.isEmpty)
    }

    @Test func fieldsAndShortCircuitAskNothing() throws {
        for property in [Claim.field, .guarded] {
            let machine = try start(failAt: 0)
            let root = try machine._systemModelForStep()
            let failures = try machine.violatedInvariants(checking: [property], atLevel: 1)
            #expect(failures.isEmpty)
            #expect(root.attempts.isEmpty)
            #expect(root.answers.isEmpty)
        }
    }

    @Test func repeatedSelectedReadsStopAtTheSameSilentWitness() throws {
        let machine = try start(failAt: 1)
        let root = try machine._systemModelForStep()
        let failures = try machine.violatedInvariants(checking: [.twice], atLevel: 1)
        #expect(failures.isEmpty)
        #expect(root.answers == [true, true])
        #expect(root.attempts == [1])
    }

    @Test func observerVisitsItsOwnRowWithoutConsumingThePendingPoll() throws {
        let machine = try start()
        let root = try machine._systemModelForStep()
        var guest: [RecordedChoice] = []
        var edges: [Int] = []
        let result = try CheckerRun.run(initialMachines: [machine], maximumStates: 2,
            checking: .init(properties: [.twice], checkDeadlock: false), stopOnViolation: true) { event in
            switch event {
            case .state(_, _, true, _, _):
                // The two enabledness reads have suspended the outer row at arm zero.
                #expect(root.attempts == [1])
                try machine.visitOutcomes(for: nil) { outcome in
                    if case .step(let step) = outcome {
                        #expect(step.action == 1)
                        guest.append(try #require(step.recordedBinding().choice))
                    }
                    return true
                }
                #expect(root.attempts == [1, 1, 1, 2])
            case .edge(let source, let action, let target):
                #expect(source == target)
                edges.append(action)
            default: break
            }
        }
        #expect(guest == [binding(0), binding(1)])
        #expect(edges == [1, 1])
        #expect(root.attempts == [1, 1, 1, 2, 1, 2])
        #expect(root.answers == [true, true])
        #expect(result.completion == .exhausted && result.states == 1 && result.edges == 2)
    }

    // Readiness.tla: resume, disabled, observed and late. An observer can
    // disconnect after the first notification without changing the trace.
    @Test(arguments: [false, true])
    func admissionAndExpansionShareTheSamePhysicalChoices(stayConnected: Bool) throws {
        try expand(.twice, attempts: [1, 1, 2], answers: [true, true], connected: stayConnected)
        try expand(.disabled, attempts: [2, 1, 1], answers: [false, false], connected: stayConnected)
        try expand(.observed, attempts: [1, 1, 2], answers: [true, true, false], connected: stayConnected)
        try expand(.twice, attempts: [1, 1], answers: [true, true], connected: stayConnected, lateFault: true)
    }

    private func expand(_ claim: Claim, attempts: [Int], answers: [Bool], connected: Bool, lateFault: Bool = false) throws {
        let machine = try start(failAt: lateFault ? 1 : 2)
        let root = try machine._systemModelForStep()
        var edges: [RecordedChoice] = []
        var faults: [Int] = []
        let (result, _) = try CheckerRun.validate(initialMachines: [machine], maximumStates: 2,
            checking: .init(properties: [claim], checkDeadlock: false), stopOnViolation: true,
            stopOnReachability: false, fairness: [], retaining: true) { observation in
            guard connected || edges.isEmpty else { return }
            switch observation.event {
            case .edge(let source, let action, let target):
                #expect(source == target && action == 1)
                edges.append(try #require(observation.choice))
            case .evaluationFailure(_, let action, .assertionFailed):
                #expect(observation.choice == nil)
                faults.append(action)
            default: break
            }
        }
        let count = lateFault ? 1 : 2
        #expect(root.firstWitness == binding(0))
        #expect(root.answers == answers)
        #expect(root.attempts == attempts)
        #expect(result.states == 1 && result.edges == count)
        #expect(result.violatedInvariants.isEmpty)
        #expect(edges == (connected ? (0..<count).map(binding) : [binding(0)]))
        if lateFault {
            guard case .evaluationFailure(.assertionFailed) = result.completion else {
                Issue.record("The second physical poll must fail during expansion")
                return
            }
        } else {
            #expect(result.completion == .exhausted)
        }
        #expect(faults == (connected && lateFault ? [1] : []))
    }

    @Test("An initial-only stop replay ends at the first silent poll, before its failing sibling")
    func replayRejectsSilentStop() throws {
        let start = try start(failAt: 1)
        let root = try start._systemModelForStep()
        let initial = try #require(try start._recordedTurn(nil, from: nil, to: start.snapshot))
        var machine = try SystemSnapshot<Polling>.replayStart(in: [start], matching: initial)
        do {
            try machine.replay(afterStart: [])
            try machine.validateFinding(nil, after: 0)
            Issue.record("A silent poll was accepted as a deadlock")
        } catch CounterexampleReplayError.findingMismatch(let step) {
            #expect(step == 0)
        }
        #expect(machine.snapshot == start.snapshot)
        #expect(root.firstWitness == binding(0))
        #expect(root.attempts == [1])
    }

    @Test("A VIEW redirect discards only the second start’s suspended choice", arguments: [false, true])
    func redirectedDemand(representativeFails: Bool) throws {
        let first = try start(failAt: representativeFails ? 1 : 2)
        let root = try first._systemModelForStep()
        var other = try start(failAt: representativeFails ? 2 : 1)._systemModelForStep()
        // The second start must answer its constraint before the VIEW lookup.
        other.requiresEnabledPoll = true
        let redirected = try Machine._ownedProjection(other, binding: .root)
        try #require(first.snapshot != redirected.snapshot)
        var checking = ModelChecks<Claim>(properties: [.twice], checkDeadlock: false)
        checking.capturesIdentityEvidence = true
        var published: [Machine.Identity] = []
        var receipts: [RecordedChoice] = []
        let (result, _) = try CheckerRun.validate(initialMachines: [first, redirected], maximumStates: 2,
            checking: checking, stopOnViolation: true, stopOnReachability: false, fairness: [], retaining: true,
            identity: { _, _ in 0 }) { observation in
            switch observation.event {
            case .state(_, let snapshot, _, _, _):
                #expect(observation.choice == nil)
                published.append(snapshot)
            case .edge(let source, let action, let target):
                #expect(source == target && action == 1)
                receipts.append(try #require(observation.choice))
            default: break
            }
        }
        #expect(result.identityEvidence?.omittedInitial == true)
        #expect(published == [first.snapshot])
        #expect(root.answers == [true, true])
        #expect(other.answers == [true])
        #expect(other.firstWitness == binding(0))
        #expect(other.attempts == [1])
        if representativeFails {
            guard case .evaluationFailure(.assertionFailed) = result.completion else {
                Issue.record("The representative must resume its failing second alternative")
                return
            }
            #expect(root.attempts == [1, 1])
            #expect(receipts == [binding(0)])
        } else {
            #expect(result.completion == .exhausted)
            #expect(root.attempts == [1, 1, 2])
            #expect(receipts == [binding(0), binding(1)])
        }
    }

    @Test("Settling resumes the concrete redirected start’s own readiness demand", arguments: [false, true])
    func redirectedActorReadiness(lateFault: Bool) throws {
        var root = try start()._systemModelForStep()
        root.admission = Locked([])
        var other = try start(failAt: lateFault ? 1 : 2)._systemModelForStep()
        other.admission = Locked([])
        other.requiresEnabledPoll = true
        let first = try Machine._ownedProjection(root, binding: .root)
        let redirected = try Machine._ownedProjection(other, binding: .root)
        try #require(first.snapshot != redirected.snapshot)
        var request = CheckRequest<Machine>("Polling", checking: [.twice], deadlock: nil,
                                            starts: { _ in [first, redirected] })
        request.collectRuns = true
        let starts = try request.initialMachines()
        let result = try CheckerRun.validate(initialMachines: starts, maximumStates: 2,
            checking: request.checking.retainingGraph, stopOnViolation: true, stopOnReachability: false,
            fairness: [], retaining: true, identity: { _, _ in 0 }) { _ in }
        try #require(result.summary.completion == .exhausted)
        let retained = try #require(result.graph)
        #expect(retained.topology.count == 1 && retained.topology.targets == [1, 1])
        #expect(root.answers == [true, true])
        #expect(root.attempts == [1, 1, 2])
        #expect(other.answers == [true])
        #expect(other.firstWitness == binding(0))
        #expect(other.attempts == [1])

        // Both starts matter to the actor. Only the representative has a complete row.
        var evidence = try #require(result.summary.runEvidence as? RunEvidence<Machine>)
        do {
            let verdict = try Machine._checkSettling(from: starts, maximumStates: 2, evidence: &evidence)
            #expect(!lateFault)
            guard case .settles(longestRun: 0) = verdict else {
                Issue.record("Both concrete starts have only silent turns")
                return
            }
            #expect(other.attempts == [1, 1, 2])
        } catch let failure as MachineActionEvaluationFailure<Int> {
            #expect(lateFault && failure.action == 1)
            guard case .assertionFailed = failure.reason else { throw failure }
            #expect(other.attempts == [1, 1])
            #expect(evidence.incomplete)
        }
        #expect(other.answers == [true])
        #expect(root.attempts == [1, 1, 2])
    }

    @Test func anExcludedCandidatePublishesNothingAndNeverResumes() throws {
        let machine = try start(failAt: 1, excluded: true)
        let root = try machine._systemModelForStep()
        var published = 0
        #expect(throws: ExplorationError.noInitialStates) {
            _ = try CheckerRun.run(initialMachines: [machine], maximumStates: 2,
                checking: .init(properties: [.twice], checkDeadlock: false), stopOnViolation: true) { _ in
                published += 1
            }
        }
        #expect(published == 0)
        #expect(root.attempts == [1])
        #expect(root.answers == [true, true])
    }

    @Test func exhaustiveIdleFailsBeforeAdmissionOrExpansion() throws {
        let machine = try start(failAt: 1)
        let root = try machine._systemModelForStep()
        var published = 0
        do {
            _ = try CheckerRun.run(initialMachines: [machine], maximumStates: 2,
                checking: .init(properties: [.observed], checkDeadlock: false), stopOnViolation: true) { _ in
                published += 1
            }
            Issue.record("A silent witness cannot discharge an exhaustive idle observation")
        } catch NativeMachineEvaluationError.assertionFailed {}
        #expect(published == 0)
        #expect(root.attempts == [1, 1])
        #expect(root.firstWitness == binding(0))
        #expect(root.answers.isEmpty)
    }

    @Test("Delayed owned and linked temporal predicates borrow the same exhaustive poll row")
    func delayedReadiness() throws {
        let machine = try start()
        let root = try machine._systemModelForStep()
        let graph = try ReachabilityGraph(initialMachines: [machine], maximumStates: 2,
            checking: .init(properties: [.nestedReadiness], checkDeadlock: false))
        #expect(graph.temporalResults[.nestedReadiness]?.status == .satisfied)
        #expect(root.answers == [true, true, false])
        #expect(root.attempts == [1, 1, 2])

        let admissions = Locked<[Bool]>([])
        var nested = try start()._systemModelForStep()
        nested.admission = admissions
        let child = try Machine._ownedProjection(nested, binding: .root)
        let parts = [SystemMemberState(child)]
        let owner = SystemSnapshot<LinkedPolling>(configuration: child.settings,
            owner: NetworkOwner(SerialSites(parts)))
        let linked = try ReachabilityGraph(initialMachines: [owner], maximumStates: 2,
            checking: .init(properties: [.networkReadiness, .nestedReadiness], checkDeadlock: false))
        #expect(linked.temporalResults[.networkReadiness]?.status == .satisfied)
        #expect(linked.temporalResults[.nestedReadiness]?.status == .satisfied)
        #expect(nested.answers == [true, true, false, false, false])
        #expect(admissions.withLock { $0 } == [true])
        #expect(nested.attempts == [1, 1, 2])

        let sites = [SystemMemberState(owner)]
        let enclosing = SystemSnapshot<NestedPolling<LinkedPolling>>(configuration: child.settings,
                                                      owner: NetworkOwner(SerialSites(sites)))
        let carried = try ReachabilityGraph(initialMachines: [enclosing], maximumStates: 2,
            checking: .init(properties: [.networkReadiness, .nestedReadiness], checkDeadlock: false))
        #expect(carried.temporalResults[.networkReadiness]?.status == .satisfied)
        #expect(carried.temporalResults[.nestedReadiness]?.status == .satisfied)
        #expect(nested.answers == [true, true, false, false, false, true, true, false, false, false])
        #expect(admissions.withLock { $0 } == [true, true])
        #expect(nested.attempts == [1, 1, 2, 1, 1, 2])
    }

    @Test("A lifted state query leaves the previous child cursor untouched and consumes its own choices once")
    func pendingMemberPredicate() throws {
        typealias Owner = SystemSnapshot<LinkedPolling>
        func holder(_ child: Machine) -> Owner {
            let parts = [SystemMemberState(child)]
            return Owner(configuration: child.settings, owner: NetworkOwner(SerialSites(parts)))
        }
        let child = try start()
        let root = try child._systemModelForStep()
        let quiet = CountedTree(tree: ReadinessTree(), excluded: false)
        let before = try holder(Machine._ownedProjection(quiet, binding: .root))
        let after = holder(child)
        let prior = PendingSource(before), current = PendingSource(after)
        let claims = try after._temporalBindings(checking: [.nestedReadiness])
        let leaf = try #require(claims[.nestedReadiness]?.condition.predicates.first)
        #expect(throws: ReadinessError.sourceSnapshotMismatch) {
            try leaf(after, after, reading: prior.query)
        }
        #expect(root.attempts.isEmpty && quiet.attempts.isEmpty)
        let busy = try leaf(after, after, reading: current.query(from: prior))
        #expect(busy && root.attempts == [1, 1, 2] && quiet.attempts.isEmpty)
        let idle = try leaf(before, before, reading: prior.query)
        #expect(!idle && quiet.attempts == [1, 2])
        var choices: [RecordedChoice] = []
        try current.visit { event in
            if case .step(let step) = event { choices.append(try #require(step.recordedBinding().choice)) }
            return true
        }
        try prior.visit { event in
            if case .step = event { Issue.record("The disarmed site cannot produce a move") }
            return true
        }
        #expect(choices == [binding(0), binding(1)])
        #expect(root.attempts == [1, 1, 2] && quiet.attempts == [1, 2])
    }

    @Test("A delayed member predicate finishes only its room-hidden poll and reuses it for enabledness",
          arguments: [false, true])
    func delayedBlockedTurn(enabledOnly: Bool) throws {
        typealias Owner = SystemSnapshot<LinkedPolling>
        let child = try start()
        let root = try child._systemModelForStep()
        let parts = [SystemMemberState(child)]
        let owner = Owner(configuration: child.settings, owner: NetworkOwner(SerialSites(parts)))
        let property: Claim = enabledOnly ? .enabledOnly : .nestedReadiness
        let claims = try owner._temporalBindings(checking: [property])
        let leaf = try #require(claims[property]?.condition.predicates.first)
        let source = PendingSource(owner, observingIdle: leaf.needsReadiness)
        let fronts = try #require(owner.linkedSource(reading: source.query))
        var offers = 0, rejected: [Int] = [], actions: [Int] = []
        try owner.visitBindings(owner.row, selected: nil, room: {
            offers += 1
            return offers != 1
        }, consuming: true, fronts: fronts) { event in
            switch event {
            case .attempt: break
            case .capacityRejected(let action): rejected.append(action)
            case .step(let step): actions.append(step.action)
            }
            return true
        }
        #expect(offers == 2 && rejected == [1] && actions.isEmpty)
        #expect(root.attempts == [2])
        let readiness = try #require(source.completedIdle)
        let row = CompletedRow<Owner>(source: .init(snapshot: owner, actions: actions[...], omitted: [], readiness: readiness),
                                      destination: nil)
        let answer = try leaf(owner, owner, reading: .init(binding: .owned(row)))
        #expect(answer)
        #expect(root.answers == [true, true, false])
        #expect(root.attempts == (enabledOnly ? [2, 1] : [2, 1, 1]))
        #expect(root.firstWitness == binding(0))
    }

    private func blockedNetwork() throws -> (SystemSnapshot<BlockedPolling>, CountedTree) {
        let child = try start()
        let root = try child._systemModelForStep()
        let bell = StartingBell()
        let driver = Driver(receiver: bell, inbox: .init(capacity: 1), outbox: .init(capacity: 0), offers: [], tickets: [])
        let parts = [SystemMemberState(child), SystemMemberState(bell, driver: driver)]
        let owner = SystemSnapshot<BlockedPolling>(configuration: child.settings,
                                                   owner: NetworkOwner(SerialSites(parts)))
        return (owner, root)
    }

    @Test("Completing an empty network row for root claims shares the hidden poll with its member",
          arguments: [false, true])
    func delayedBlockedRoot(includeMember: Bool) throws {
        let (owner, root) = try blockedNetwork()
        try checkBlockedClaims(owner, root, includeMember: includeMember)
    }

    @Test("An enclosing linked member lends its projected idle evidence to both carried network claims",
          arguments: [false, true])
    func delayedBlockedNetwork(includeMember: Bool) throws {
        let (inner, root) = try blockedNetwork()
        let parts = [SystemMemberState(inner)]
        let owner = SystemSnapshot<NestedPolling<BlockedPolling>>(configuration: inner.settings,
                                                                 owner: NetworkOwner(SerialSites(parts)))
        try checkBlockedClaims(owner, root, includeMember: includeMember)
    }

    private func checkBlockedClaims<Spec: PollingNetwork>(_ owner: SystemSnapshot<Spec>,
                                                         _ root: CountedTree, includeMember: Bool) throws {
        var claims: Set<Claim> = [.networkReadiness, .networkDrains]
        if includeMember { claims.insert(.enabledOnly) }
        let graph = try ReachabilityGraph(initialMachines: [owner], maximumStates: 2,
            checking: .init(properties: claims, checkDeadlock: false))
        // No routed move and no queued message. The worker's hidden left poll
        // is the only evidence distinguishing this network from an idle one.
        #expect(graph.stateCount == 1 && graph.edgeCount == 0)
        #expect(graph.temporalResults[.networkReadiness]?.status == .satisfied)
        #expect(graph.temporalResults[.networkDrains]?.status == .violated)
        if includeMember { #expect(graph.temporalResults[.enabledOnly]?.status == .satisfied) }
        #expect(root.answers == (includeMember ? [true, true, false] : []))
        #expect(root.attempts == [2, 1, 1])
        #expect(root.firstWitness == binding(0))
    }

    @Test("A leaf behind a room guard lends its first success to idle, or receives the completed sites",
          arguments: [false, true])
    func delayedBlockedLeaf(memberFirst: Bool) throws {
        typealias Owner = _CheckedSubject<LeafRoomListener>
        var owner = try Owner(configuredWith: .init())
        try owner.step(._inside_sender(.first))
        try owner.step(.deliver_sender_outputs)
        // The output queue is empty. Deny room at the surrounding boundary
        // so the queue itself cannot settle idle before the publisher runs.
        let source = PendingSource(owner, observingIdle: true)
        let fronts = try #require(owner.linkedSource(reading: source.query))
        var rejected: [Owner.Action] = []
        try owner.visitBindings(owner.row, selected: nil, room: { false }, consuming: true, fronts: fronts) { event in
            if case .capacityRejected(let action) = event { rejected.append(action) }
            if case .step = event { Issue.record("The enclosing boundary has no room") }
            return true
        }
        #expect(rejected == [._inside_sender(.publish)])
        let readiness = try #require(source.completedIdle)
        let row = CompletedRow<Owner>(source: .init(snapshot: owner, actions: [], omitted: [], readiness: readiness),
                                      destination: nil)
        let query = _AuthoredCursor.Query(binding: .owned(row))
        let claims = try owner._temporalBindings(checking: [.sender(.ready)])
        let ready = try #require(claims[.sender(.ready)]?.condition.predicates.first)
        if memberFirst { #expect(try ready(owner, owner, reading: query)) }
        let model = try owner._systemModel(reading: query)
        #expect(!model.isIdle)
        let network = try row.source.network(for: owner)
        guard case .linked(let result) = network.completedIdle else {
            Issue.record("The complete local sites must be available to the next claim")
            return
        }
        #expect(result.children[.init(index: 0, copy: nil)] == [1: false, 2: true])
        #expect(try ready(owner, owner, reading: query))
    }

    @Test("Two delayed predicates share the same room-hidden poll across the completed row")
    func delayedBlockedTurnAcrossClaims() throws {
        let (owner, root) = try blockedNetwork()
        let graph = try ReachabilityGraph(initialMachines: [owner], maximumStates: 2,
            checking: .init(properties: [.enabledOnly, .nestedReadiness], checkDeadlock: false))
        #expect(graph.stateCount == 1 && graph.edgeCount == 0)
        #expect(graph.temporalResults[.enabledOnly]?.status == .satisfied)
        #expect(graph.temporalResults[.nestedReadiness]?.status == .satisfied)
        #expect(root.answers == [true, true, false, true, true, false])
        // The row tries the disarmed right poll. Local enabledness takes the first
        // left arm and idle projection finishes the second without restarting it.
        #expect(root.attempts == [2, 1, 1])
        #expect(root.firstWitness == binding(0))
    }

    @Test func liveReadsSkipOutputProjectionUntilTheCheckedTurn() throws {
        let projected = Locked<[Int]>([])
        var root = try start()._systemModelForStep()
        root.pollOutput = { arm in
            projected.withLock { $0.append(arm) }
            return TransitionEffectObservation(arm, named: "polled", fields: [.init("arm", arm)])
        }
        let child = try Machine._ownedProjection(root, binding: .root)
        let parts = [SystemMemberState(child)]
        let owner = SystemSnapshot<LinkedPolling>(configuration: child.settings,
                                                owner: NetworkOwner(SerialSites(parts)))
        #expect(try !child._liveState.tree.isIdle)
        #expect(try owner._liveState.observedIdle == false)
        #expect(try child._ownedEnabled(1))
        #expect(try owner.isEnabled(1))
        #expect(root.attempts == [1, 2, 1, 1, 1])
        #expect(projected.withLock { $0.isEmpty })

        let pending = PendingSource(owner, observingIdle: true)
        #expect(try !owner.isIdle(reading: pending.query))
        #expect(projected.withLock { $0 } == [0, 1])
        var received: [Int] = []
        try pending.visit { event in
            guard case .step(let step) = event else { return true }
            let receipt = try #require(step.receipt)
            let nested = try #require(receipt.nested[0])
            #expect(receipt.choice == binding(received.count))
            #expect(nested.choice == receipt.choice)
            #expect(nested.taken.map(\.method) == ["receive"])
            received += try nested.taken.map { try $0.output.value(as: Int.self) }
            return true
        }
        #expect(received == [0, 1])
        #expect(projected.withLock { $0 } == received)
        #expect(root.attempts == [1, 2, 1, 1, 1, 1, 1, 2])
    }

    @Test func liveAndExhaustiveObservationsHaveSeparateLifetimes() throws {
        let machine = try start(failAt: 1)
        let live = try machine._liveState
        #expect(!live.tree.isIdle && !live.tree.left.isIdle && live.tree.right.isIdle)
        #expect(live.attempts == [1, 2])
        do {
            _ = try machine.isIdle
            Issue.record("The second binding should have failed")
        } catch NativeMachineEvaluationError.assertionFailed {}
        #expect(live.attempts == [1, 2, 1, 1])
    }
}

/// Log actual turn entries on the generated tree. Setup supplies its fields.
/// The checked run has no further inputs. The log stays outside state identity.
private struct CountedTree: _LinkedComposable {
    static var _bindServices: (@Sendable (inout Self, ServiceCalls?) throws -> Void)? { nil }
    static func _heldFields<Visitor: _HeldFieldVisitor<Self>>(into visitor: inout Visitor) throws(Visitor.Failure) {
        visitor.setting { _ownedIdentity($0.tree) }
        if visitor.finished { return }
        visitor.setting { $0.excluded }
        if visitor.finished { return }
        visitor.setting { $0.requiresEnabledPoll }
    }

    var tree: ReadinessTree
    private let calls = Locked<[Int]>([])
    var attempts: [Int] { calls.withLock { $0 } }
    // A later failure aborts idle projection before the getter can return.
    private let witness = Locked<RecordedChoice?>(nil)
    var pollOutput: (@Sendable (Int) -> TransitionEffectObservation)?
    var firstWitness: RecordedChoice? { witness.withLock { $0 } }

    private let reads = Locked<[Bool]>([])
    var answers: [Bool] { reads.withLock { $0 } }
    let excluded: Bool
    var requiresEnabledPoll = false

    init(tree: ReadinessTree, excluded: Bool) {
        self.tree = tree
        self.excluded = excluded
    }

    func answer(_ result: Bool) -> Bool {
        reads.withLock { $0.append(result) }
        return result
    }

    func enabled(_ site: Int, reading query: _AuthoredCursor.Query) throws -> Bool {
        answer(try SystemSnapshot<Polling>._ownedEnabled(site, on: self, query: query))
    }

    typealias _Said = Never
    typealias _Action = Int
    typealias _Input = Int
    typealias _Turn = _OwnedTurn
    var _said: [Never] = []
    var _linkedFormal: TLAValue { tree._linkedFormal }
    var _finished: Bool { tree._finished }
    static func _ownedAction(_ turn: _Turn) -> Int? { turn.number }
    func _turnIsCurrent(_ turn: _OwnedTurn) -> Bool { tree._turnIsCurrent(turn) }
    func _turns<E: Error>(_ visit: (_Turn) throws(E) -> Void) throws(E) { try tree._turns(visit) }
    mutating func _observeOwned(_ enabled: _OwnedReadiness) { tree._observeOwned(enabled) }
    mutating func _take(_ turn: _Turn, includeStutters: Bool, services: ServiceCalls?,
                        choices: ChoiceScript?, assertions: _AuthoredAssertions?) throws -> Bool {
        calls.withLock { $0.append(turn.number) }
        let accepted = try tree._take(turn, includeStutters: includeStutters, services: services, choices: choices, assertions: assertions)
        if accepted {
            // Like a generated handler, project its argument only when the
            // surrounding operation retains the invocation.
            if let pollOutput, let arm = choices?.recorded(inside: turn.number)?.taken.first {
                assertions?.consumed(pollOutput(arm), from: "left", handler: "receive", location: nil)
            }
            witness.withLock { value in
                if value == nil { value = choices?.recorded(inside: turn.number) }
            }
        }
        return accepted
    }
    static func _sends(_ turn: _Turn) -> LinkSlots { ReadinessTree._sends(turn) }
    static func _sends(_ input: Int) -> LinkSlots { .none }
    var admission: Locked<[Bool]>?
    mutating func _apply(_: Int, admitted: Bool, choices _: ChoiceScript?, assertions _: _AuthoredAssertions?) -> Bool {
        admission?.withLock { $0.append(admitted) }
        guard admission != nil, !tree.left.witness.armed else { return false }
        tree.arm(failAt: 2)
        return true
    }
}

private enum Polling: SystemSpecification {
    static func _visitOwnerInputs(_ model: Model, pools _: MemberIDPools, _ visit: (Action) throws -> Void) throws {
        if model.admission != nil { try visit(3) }
    }
    static var _ownerInputs: [String: String] { ["tryInput": "tryInput"] }
    static func _isInput(_ action: Action) -> Bool { action == 3 }
    @TaskLocal static var renders: Locked<[Int]>?
    static func _inputCall(_ action: Action) -> (FormalActionCall, [String])? {
        renders?.withLock { $0.append(action) }
        return action == 3 ? (.init(name: "tryInput", arguments: []), []) : nil
    }
    static func _acceptsArguments(_ action: Action, on model: Model, refusals: RefusalReasons?) throws -> Bool {
        model.admission?.withLock { $0.append(false) }
        return action == 3 && model.admission != nil
    }
    typealias Model = CountedTree
    typealias Action = Int
    typealias Output = Never
    typealias SystemEffects = NoWiredEffects
    enum Property: CaseIterable {
        case field, guarded, twice, disabled, observed, nestedReadiness, networkReadiness, enabledOnly, networkDrains
    }
    static var claims: [SystemClaim<Self>] {
        [
            .invariant(.field, name: "field", observesSystem: .fields) { root, _ in root.tree.left.witness.armed },
            .invariant(.guarded, name: "guarded", observesSystem: .fields) { tree, query in
                try tree.tree.left.witness.failAt == 0 || tree.enabled(1, reading: query)
            },
            .invariant(.twice, name: "twice", observesSystem: .fields) { tree, query in
                try tree.enabled(1, reading: query) && tree.enabled(1, reading: query)
            },
            .invariant(.disabled, name: "disabled", observesSystem: .fields) { tree, query in
                try !tree.enabled(2, reading: query) && !tree.enabled(2, reading: query)
            },
            .temporal(.enabledOnly, name: "enabledOnly", observesSystem: .fields, readsEnabledness: true,
                      shape: .eventually(.state)) { root, query in
                .eventually(try root.enabled(1, reading: query) && root.enabled(1, reading: query) && !root.enabled(2, reading: query))
            },
            .temporal(.nestedReadiness, name: "nestedReadiness", shape: .eventually(.state)) { root, query in
                let busy = root.answer(!root.tree.isIdle && !root.tree.left.isIdle && root.tree.right.isIdle)
                let ready = try busy && root.enabled(1, reading: query) && !root.enabled(2, reading: query)
                guard root.admission != nil else { return .eventually(ready) }
                // Outside inputs of this child aren't offered by its holder.
                return .eventually(try ready && !root.enabled(3, reading: query) && !root.enabled(3, reading: query))
            },
            .invariant(.observed, name: "observed") { root, _ in
                root.answer(!root.tree.isIdle)
                    && root.answer(!root.tree.left.isIdle)
                    && !root.answer(!root.tree.right.isIdle)
            }
        ]
    }
    @TaskLocal static var projections: Locked<Int>?
    static func _ownerProjection(_: Model, exported _: Bool) throws -> TLAStateProjection {
        projections?.withLock { $0 += 1 }
        return try _nativeFormalProjection([])
    }
    static var _ownerTurnCount: Int { 2 }
    static var _ownerFieldNames: [String] { [] }
    static var name: String { "Polling" }
    static var _transport: WritableKeyPath<Model, _InstalledTransport?>? { nil }
    static var members: [SystemMember<Self>] { [] }
    // This counted owner exposes poll site numbers directly. It has no member action table.
    static func _insideAction(_: Action) -> (Int, any Hashable & Sendable)? { nil }
    static func _boundCall(_ action: Action) -> FormalActionCall? {
        .init(name: "poll", arguments: [.int(action)])
    }
    static var wires: [SystemWire<Self>] { [] }
    static func _sends(_: Int) -> LinkSlots { .none }
    static func _sends(_: _OwnedTurn) -> LinkSlots { .none }
    static var handlers: [SystemHandler<Self>] { [] }
    static var _assumptions: [SystemAssumption<Model>] { [] }
    static var _stateConstraints: [SystemStateConstraint<Model>] {
        // The rejected root still owes its selected safety predicate.
        [("admit", .fields, { value, query in
            guard !value.excluded else { return false }
            return try !value.requiresEnabledPoll || value.enabled(1, reading: query)
        })]
    }
    static var _actionConstraints: [SystemActionConstraint<Model>] {
        [("armingEnablesPoll", .fields, { before, after, query in
            guard !before.tree.left.witness.armed, after.tree.left.witness.armed else { return true }
            return try !before.enabled(1, reading: query) && after.enabled(1, reading: query)
        })]
    }
    static var queueOverfill: Property? { nil }
    static var unacceptedMessage: Property? { nil }
    static var stuckMailbox: Property? { nil }
    static func output(_: TransitionEffectObservation) throws -> Output {
        throw ModelCompositionError.missingBinding(Model.self, "output")
    }
    static func load(_ models: SystemModels) throws -> Model { try models._root(as: Model.self) }
    static func perform(_ action: Action, on _: inout Model, choices _: ChoiceScript?,
                        assertions _: _AuthoredAssertions?) throws -> TransitionEffectObservation? {
        throw ModelCompositionError.unsupportedInput(Model.self, action)
    }
    static func store(_: Model, into _: SystemModels) throws -> [SystemMemberState] { [] }
}

/// Reuse the same counted receiver through the actual linked member route.
private enum LinkedPolling: PollingNetwork {
    static func load(_ models: SystemModels) throws -> SerialSites {
        SerialSites(models.members, observedIdle: models._isIdle)
    }
    static var claims: [SystemClaim<Self>] {
        [.temporal(.networkReadiness, name: "networkReadiness", shape: .eventually(.state)) { root, _ in
            .eventually(root.observedIdle == false)
        }]
    }
    static var members: [SystemMember<Self>] {
        [SystemMember(SystemSnapshot<Polling>.self, role: "worker", linked: true,
                      action: { $0 }, memberAction: { $0 }, property: { $0 })]
    }
}

/// Only the left poll reserves two slots in the bell's one-place inbox.
private enum BlockedPolling: PollingNetwork {
    static func load(_ models: SystemModels) throws -> SerialSites {
        SerialSites(models.members, observedIdle: models._isIdle)
    }
    static var claims: [SystemClaim<Self>] {
        [
            .temporal(.networkReadiness, name: "networkReadiness", shape: .eventually(.state)) { root, _ in
                .eventually(root.observedIdle == false)
            },
            .temporal(.networkDrains, name: "networkDrains", shape: .eventually(.state)) { root, _ in
                .eventually(root.observedIdle == true)
            }
        ]
    }

    private static func lift<T>(_: T) -> Property { .field }
    static var members: [SystemMember<Self>] {
        [SystemMember(SystemSnapshot<Polling>.self, role: "worker", linked: false,
                      action: { $0 }, memberAction: { $0 }, property: { $0 }),
         SystemMember(StartingBell.self, role: "bell", linked: true,
                      action: { _ in 3 }, memberAction: { _ in nil }, property: lift)]
    }
    static var wires: [SystemWire<Self>] {
        [SystemWire(sendingTo: 1, StartingBell._checkerSubject, from: 2, role: "bell", port: 1, capacity: 1,
                    delivery: 3, receiver: StartingBell.self, input: StartingBell._stepInput,
                    operation: StartingBell._deliveryOperation)]
    }
    static func _sends(_ site: _OwnedTurn) -> LinkSlots {
        site.box == 1 && site.turn == 1 ? LinkSlots([0, 2]) : .none
    }
}

private enum NestedPolling<Inner: PollingNetwork>: PollingNetwork where Inner.Configuration == EmptyModelConfiguration {
    static var members: [SystemMember<Self>] {
        [SystemMember(SystemSnapshot<Inner>.self, role: "network", linked: true,
                      action: { $0 }, memberAction: { $0 }, property: { $0 })]
    }
}

private enum MixedPolling: PollingNetwork {
    private static func lift<T>(_: T) -> Property { .field }
    static var members: [SystemMember<Self>] {
        [SystemMember(SystemSnapshot<Polling>.self, role: "worker", linked: false,
                      action: { $0 }, memberAction: { $0 }, property: { $0 }),
         SystemMember(copiesOf: SystemSnapshot<Polling>.self, role: "copies", linked: false,
                      action: { $0.number * 10 + $1 },
                      memberAction: { $0 > 10 ? (MemberID(number: $0 / 10), $0 % 10) : nil }, property: { $0 }),
         SystemMember(StartingBell.self, role: "bell", linked: true,
                      action: { _ in 3 }, memberAction: { _ in nil }, property: lift)]
    }

    static func load(_ models: SystemModels) throws -> SerialSites {
        if models._isIdle != nil {
            func observe(_ value: CountedTree) {
                _ = value.answer(value.tree.isIdle)
                _ = value.answer(value.tree.left.isIdle)
                _ = value.answer(value.tree.right.isIdle)
            }
            observe(try models.model(0, as: SystemSnapshot<Polling>.self))
            for child in try models.copies(1, as: SystemSnapshot<Polling>.self).values { observe(child) }
        }
        return SerialSites(models.members, observedIdle: models._isIdle)
    }
}

private enum CopiedPolling: PollingNetwork {
    static var members: [SystemMember<Self>] {
        [SystemMember(copiesOf: SystemSnapshot<Polling>.self, role: "worker", linked: true,
                      action: { $0.number * 10 + $1 },
                      memberAction: { $0 > 10 ? (MemberID(number: $0 / 10), $0 % 10) : nil }, property: { $0 })]
    }
}

private protocol PollingNetwork: SystemSpecification where Model == SerialSites, Action == Int, Output == Never,
    Property == Polling.Property, SystemEffects == NoWiredEffects {}

extension PollingNetwork {
    static func _visitOwnerInputs(_: Model, pools _: MemberIDPools, _: (Action) throws -> Void) throws {}
    static func _isInput(_: Action) -> Bool { false }
    static func _acceptsArguments(_: Action, on _: Model, refusals: RefusalReasons?) throws -> Bool { false }
    static var _ownerFieldNames: [String] { [] }
    static var name: String { "LinkedPolling" }
    static var _transport: WritableKeyPath<Model, _InstalledTransport?>? { nil }
    static var _hasLinkedMembers: Bool { true }
    static var _links: [SystemLink] { [] }
    static func _insideAction(_ action: Int) -> (Int, any Hashable & Sendable)? { (0, action) }
    static var wires: [SystemWire<Self>] { [] }
    static func _sends(_: Int) -> LinkSlots { .none }
    static func _sends(_: _OwnedTurn) -> LinkSlots { .none }
    static var handlers: [SystemHandler<Self>] { [] }
    static var claims: [SystemClaim<Self>] { [] }
    static var _assumptions: [SystemAssumption<Model>] { [] }
    static var _stateConstraints: [SystemStateConstraint<Model>] { [] }
    static var _actionConstraints: [SystemActionConstraint<Model>] { [] }
    static var queueOverfill: Property? { nil }
    static var unacceptedMessage: Property? { nil }
    static var stuckMailbox: Property? { nil }
    static func output(_: TransitionEffectObservation) throws -> Output {
        throw ModelCompositionError.missingBinding(Model.self, "output")
    }
    static func load(_ models: SystemModels) throws -> Model { Model(models.members) }
    static func perform(_ action: Action, on _: inout Model, choices _: ChoiceScript?,
                        assertions _: _AuthoredAssertions?) throws -> TransitionEffectObservation? {
        throw ModelCompositionError.unsupportedInput(Model.self, action)
    }
    static func store(_ model: Model, into _: SystemModels) throws -> [SystemMemberState] { model.members }
}

/// The counted handler is the actual front of an authored driver's outbox.
private enum QueuedPolling: BellNetwork {
    static var _actionConstraints: [SystemActionConstraint<SerialSites>] {
        [("excludeReceipt", .fields, { _, _, _ in false })]
    }
    static var claims: [SystemClaim<Self>] {
        [.invariant(.observed, name: "stillQueued", observesSystem: .pending) { root, _ in
            root.members[0].driver(for: nil)?.queues.outbox?.count == 1
        }]
    }
    static var unacceptedMessage: Property? { .field }
    static var stuckMailbox: Property? { nil }
}

private enum DrainingPolling: BellNetwork {
    static func load(_ models: SystemModels) throws -> SerialSites {
        SerialSites(models.members, observedIdle: models._isIdle)
    }
    static var _actionConstraints: [SystemActionConstraint<SerialSites>] {
        [("drains", .idle, { before, after, _ in before.observedIdle == false && after.observedIdle == true })]
    }
}

private protocol BellNetwork: PollingNetwork {}

extension BellNetwork {
    private static func lift<T>(_: T) -> Property { .field }
    static var members: [SystemMember<Self>] {
        [SystemMember(StartingBell.self, role: "bell", linked: true,
                      action: { _ in 2 }, memberAction: { _ in nil }, property: lift)]
    }
    static var wires: [SystemWire<Self>] {
        [SystemWire(from: 0, receiver: StartingBell.self,
                    method: "receive", location: nil, handler: { root, _, choices, _ in
                        guard let receive = root.receive else {
                            throw ModelCompositionError.invalidWire(role: "bell", copy: nil, problem: .missingHandler)
                        }
                        try receive(choices)
                    }, capacity: 1, delivery: 1, outputPort: 1)]
    }
}
