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

    @Test func aShortCircuitedGetterNeverAsksForItsFailingTurn() throws {
        var machine = try _CheckedSubject<ReadinessQuestions>(configuredWith: .init())
        try machine.step(.arm(failAt: 0))
        let before = machine.snapshot
        #expect(try machine.violatedInvariants(checking: [.guarded], atLevel: 1).isEmpty)
        let model = try machine._systemModelForStep()
        expectAssertion { _ = try _CheckedSubject<ReadinessQuestions>._ownedEnabled(._inside_worker(.poll), on: model) }
        #expect(machine.snapshot == before)
    }

    @Test func generatedSelectionsStayPartialUntilTheSourceExpands() throws {
        var machine = try _CheckedSubject<ReadinessQuestions>(configuredWith: .init())
        #expect(try machine.violatedInvariants(checking: [.twice], atLevel: 1) == [.twice])
        try machine.step(.arm(failAt: 1))
        let before = machine.snapshot
        #expect(try machine.violatedInvariants(checking: [.twice], atLevel: 1).isEmpty)

        for alternate in 0...2 {
            #expect(try !machine.isEnabled(.arm(failAt: alternate)))
        }

        // The successful silent first binding satisfies both reads. The
        // second binding is still due when exploration visits this source.
        let turn = _CheckedSubject<ReadinessQuestions>.Action._inside_worker(.poll)
        var steps: [_CheckedSubject<ReadinessQuestions>.Action] = []
        var receipts: [RecordedChoice] = []
        var faults: [_CheckedSubject<ReadinessQuestions>.Action] = []
        let (result, _) = try CheckerRun.validate(initialMachines: [machine], maximumStates: 2,
            checking: .init(properties: [.twice], checkDeadlock: false), stopOnViolation: true,
            stopOnReachability: false, fairness: [], retaining: true) { observation in
            switch observation.event {
            case .edge(let source, let action, let target):
                #expect(source == target)
                steps.append(action)
                receipts.append(try #require(observation.choice))
            case .evaluationFailure(_, let action, .assertionFailed):
                #expect(observation.choice == nil)
                faults.append(action)
            default: break
            }
        }
        #expect(steps == [turn])
        #expect(receipts == [RecordedChoice(taken: [0], sizes: [2], values: [.int(0)], inside: 1)])
        #expect(faults == [turn])
        #expect(result.states == 1 && result.edges == 1)
        #expect(result.firstEvaluationFailure != nil)
        #expect(machine.snapshot == before)
    }

    private func checkPolls<M: StateMachine>(_ source: PendingSource<M>, attempts: [M.Action],
                                             successes: [(action: M.Action, site: Int, arm: Int)]) throws {
        var offered: [M.Action] = []
        var steps: [M.Action] = []
        var receipts: [RecordedChoice] = []
        try source.visit { event in
            switch event {
            case .attempt(let action):
                if !M._isInput(action) { offered.append(action) }
            case .capacityRejected:
                Issue.record("These silent polls need no room")
            case .step(let step):
                guard !M._isInput(step.action) else { return true }
                #expect(step.successor.snapshot == source.machine.snapshot)
                #expect(step.outputs.isEmpty && step.reply == nil)
                steps.append(step.action)
                receipts.append(try #require(step.recordedBinding().choice))
            }
            return true
        }
        #expect(offered == attempts)
        #expect(steps == successes.map { $0.action })
        let expected = successes.map {
            RecordedChoice(taken: [$0.arm], sizes: [2], values: [.int($0.arm)], inside: $0.site)
        }
        #expect(receipts == expected)
    }

    @Test("The successful poll and its failing alternative answer either order of questions", arguments: [false, true])
    func readinessAndAssertionShareThePoll(assertionFirst: Bool) throws {
        typealias Machine = _CheckedSubject<ReadinessQuestions>
        var machine = try Machine(configuredWith: .init())
        try machine.step(.arm(failAt: 1))
        let source = PendingSource(machine)
        let failure = Machine.Property.worker(.__pcal_assert_0)
        let turn = Machine.Action._inside_worker(.poll)
        let order: [Machine.Property] = assertionFirst ? [failure, .twice] : [.twice, failure]
        for property in order {
            let failed = try machine.violatedInvariants(checking: [property], atLevel: 1, reading: source.query)
            #expect(failed == (property == failure ? [failure] : []))
        }
        #expect(try machine.violatedInvariants(checking: [.twice, failure], atLevel: 1, reading: source.query) == [failure])
        try checkPolls(source, attempts: [turn, turn], successes: [(turn, 1, 0)])
    }

    @Test("A nested readiness query and the lifted assertion use the same outer turn")
    func nestedReadinessAndAssertionShareThePoll() throws {
        typealias Machine = _CheckedSubject<NestedReadinessQuestions>
        var machine = try Machine(configuredWith: .init())
        try machine.step(.arm)
        let source = PendingSource(machine)
        let failure = Machine.Property.inner(.witness(.__pcal_assert_0))
        let turn = Machine.Action._inside_inner(._inside_witness(.poll))
        #expect(try machine.violatedInvariants(checking: [.twice], atLevel: 1, reading: source.query).isEmpty)
        #expect(try machine.violatedInvariants(checking: [failure], atLevel: 1, reading: source.query) == [failure])
        #expect(try machine.violatedInvariants(checking: [.twice, failure], atLevel: 1, reading: source.query) == [failure])
        try checkPolls(source, attempts: [turn, turn], successes: [(turn, 1, 0)])
    }

    @Test("A second rejection at a selected assertion still leaves the last choice available")
    func repeatedAssertionFailureKeepsTheLastChoice() throws {
        typealias Machine = _CheckedSubject<HoldsLastChoice>
        let machine = try Machine(configuredWith: .init())
        let source = PendingSource(machine)
        let failure = Machine.Property.worker(.__pcal_assert_0)
        let turn = Machine.Action._inside_worker(.poll)
        #expect(try machine.violatedInvariants(checking: [failure], atLevel: 1, reading: source.query) == [failure])
        var attempts: [Machine.Action] = []
        var receipts: [RecordedChoice] = []
        try source.visit { event in
            switch event {
            case .attempt(let action): attempts.append(action)
            case .step(let step):
                #expect(step.action == turn)
                #expect(try step.successor._systemModelForStep().worker.accepted == 2)
                receipts.append(try #require(step.recordedBinding().choice))
            case .capacityRejected: Issue.record("The worker has no wires")
            }
            return true
        }
        #expect(attempts == [turn, turn, turn])
        #expect(receipts == [RecordedChoice(taken: [2], sizes: [3], values: [.int(2)], inside: 1)])
        #expect(try machine._systemModelForStep().worker.accepted == -1)
    }

    @Test("A selected child assertion stops admission before the failing arm can be retried")
    func liftedAssertionStopsAtTheSource() throws {
        typealias Machine = _CheckedSubject<ReadinessQuestions>
        var machine = try Machine(configuredWith: .init())
        try machine.step(.arm(failAt: 1))
        let failure = Machine.Property.worker(.__pcal_assert_0)
        var findings: [Machine.Property] = []
        let result = try CheckerRun.run(initialMachines: [machine], maximumStates: 2,
            checking: .init(properties: [.twice, failure], checkDeadlock: false), stopOnViolation: true) { event in
            switch event {
            case .invariantFailure(let property, let snapshot, let predecessor, let action):
                #expect(snapshot == machine.snapshot)
                #expect(predecessor == nil && action == nil)
                findings.append(property)
            case .edge, .evaluationFailure: Issue.record("The failed start must not expand")
            default: break
            }
        }
        #expect(findings == [failure])
        #expect(result.completion == .decisiveViolation)
        #expect(result.violatedInvariants == [failure])
        #expect(result.edges == 0)
    }

    @Test("Nested polls retain the successful arm at each physical site")
    func nestedAssertionsKeepTheirSites() throws {
        typealias Machine = _CheckedSubject<ReadinessTree>
        var tree = ReadinessTree()
        tree.both()
        tree.arm(failAt: 1)
        let machine = try Machine(configuredWith: .init())._systemStored(tree)
        let source = PendingSource(machine)
        let left = Machine.Property.left(.witness(.__pcal_assert_0))
        let right = Machine.Property.right(.witness(.__pcal_assert_0))
        // Demand the sites out of roster order. Left fails second, right first.
        for property in [right, left] {
            #expect(try machine.violatedInvariants(checking: [property], atLevel: 1, reading: source.query) == [property])
        }
        let first = Machine.Action._inside_left(._inside_witness(.poll))
        let second = Machine.Action._inside_right(._inside_witness(.poll))
        try checkPolls(source, attempts: [first, first, second, second], successes: [(first, 1, 0), (second, 2, 1)])
    }

    @Test("Linked polls with equal labels share neither a failing arm nor its successful sibling")
    func linkedAssertionKeepsTheReceiver() throws {
        var left = try ReadinessWitness(configuredWith: .init())
        try left.step(.arm(failAt: 2))
        var right = left
        try right.step(.arm(failAt: 1))
        let members = [SystemMemberState(left), SystemMemberState(right)]
        let machine = SystemSnapshot<TwinSites>(configuration: .init(value: EmptyModelConfiguration()), owner: NetworkOwner(SerialSites(members)))
        let source = PendingSource(machine)
        let failure = ReadinessWitness.Property.__pcal_assert_0
        #expect(try machine.violatedInvariants(checking: [failure], atLevel: 1, reading: source.query) == [failure])
        // Linked leaves announce a binding once, then yield its successful choices.
        try checkPolls(source, attempts: [.poll, .poll], successes: [(.poll, 1, 0), (.poll, 1, 1), (.poll, 2, 0)])
    }

    @Test func aTemporalTurnQueryUsesItsOwnMemberEvidence() throws {
        var machine = try _CheckedSubject<ReadinessQuestions>(configuredWith: .init())
        let response = try machine._temporalBindings(checking: [.pollingWhileArmed])
        let trigger = try #require(response[.pollingWhileArmed]?.condition.predicates.first)
        #expect(trigger.needsReadiness)
        #expect(try !trigger(machine, machine, reading: .observation))
        let formula = try machine._temporalBindings(checking: [.canPoll])
        let predicate = try #require(formula[.canPoll]?.condition.predicates.first)
        #expect(predicate.needsReadiness)
        #expect(try !predicate(machine, machine, reading: .observation))
        try machine.step(.arm(failAt: 1))
        // The second arm asserts. A successful enabledness read stops before it.
        #expect(try predicate(machine, machine, reading: .observation))
        #expect(try trigger(machine, machine, reading: .observation))
    }

    @Test func readingTemporalFieldsDoesNotRunAnUnrelatedTurn() throws {
        var machine = try _CheckedSubject<ReadinessClaims>(configuredWith: .init())
        let start = machine.snapshot
        try machine.step(.arm)
        let armed = machine.snapshot
        expectAssertion { _ = try machine.isIdle }

        let ids = try machine.temporalPropertyIds(checking: [.byID])
        #expect(ids == [.byID: ["1", "2"]])
        let formulas = try machine.temporalProperties(checking: [.armed, .marked, .byID])
        for property in [_CheckedSubject<ReadinessClaims>.Property.armed, .marked] {
            let leaf = try #require(formulas[property]?.predicates.first)
            #expect(try !leaf(start, start))
            #expect(try leaf(armed, armed))
        }
        let leaves = try #require(formulas[.byID]?.predicates)
        #expect(try leaves.map { try $0(start, start) } == [false, true])
        #expect(try leaves.map { try $0(armed, armed) } == [false, false])
        #expect(machine.snapshot == armed)
    }

    @Test func directLeafEnablednessRequiresASurvivingChoice() throws {
        var member = try ReadinessWitness(configuredWith: .init())
        let start = member.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "failAt is not one of its @In values")) {
            try member.send(.arm(failAt: 4))
        }
        #expect(member.snapshot == start)
        // A leaf assertion has its own generated claim. It rejects its
        // physical arm without removing a successful sibling.
        for failAt in [1, 0, 3] {
            try member.step(.arm(failAt: failAt))
            let before = member.snapshot
            let expected = failAt == 3 ? [] : [[1 - failAt]]
            #expect(try member.isEnabled(.poll) == !expected.isEmpty)
            #expect(try member.enabledActions().contains(.poll) == !expected.isEmpty)
            var choices: [[Int]] = []
            try member.visitOutcomes(for: .poll, resuming: nil) { event in
                if case .step(let step) = event {
                    #expect(step.successor.snapshot == before)
                    choices.append(try #require(step.recordedBinding().choice).taken)
                }
                return true
            }
            #expect(choices == expected)
            #expect(try member.successors().filter { $0.action == .poll }.count == expected.count)
            let failed = try member.violatedInvariants(checking: [.__pcal_assert_0], atLevel: 1)
            #expect(failed == (failAt == 3 ? [] : [.__pcal_assert_0]))
            #expect(member.snapshot == before)
        }
    }

    @Test func aSilentWitnessEndsTheLiveProbeButCheckingFindsTheLaterFault() throws {
        var machine = try _CheckedSubject<ReadinessTree>(configuredWith: .init())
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
        var machine = try _CheckedSubject<ReadinessTree>(configuredWith: .init())
        try machine.step(.arm(failAt: 0))
        expectAssertion { _ = try machine._liveState }
    }

    @Test func exhaustiveReadsReportTheSameFirstFaultAsExploration() throws {
        var machine = try _CheckedSubject<ReadinessTree>(configuredWith: .init())
        try machine.step(.arm(failAt: 3))
        let first = try #require(throws: NativeMachineEvaluationError.self) { _ = try machine.successors() }
        #expect(throws: first) { _ = try machine.isIdle }
        #expect(throws: first) { _ = try machine._liveState }
    }

    @Test func aLeftWitnessCannotSkipTheRightSubtree() throws {
        var machine = try _CheckedSubject<ReadinessTree>(configuredWith: .init())
        try machine.step(.both)
        expectAssertion { _ = try machine._liveState }
    }

    @Test func strictExecutionStillRejectsAnUnresolvedChoice() throws {
        var machine = try _CheckedSubject<ReadinessTree>(configuredWith: .init())
        #expect(throws: GeneratedMachineError.ambiguousAction) {
            try machine.sendTakingOnlyOutcome(.arm(failAt: 2))
        }
    }

    @Test func actorAndSinkObserveRawEnablednessAtEachDepth() async throws {
        let actor = try await ReadinessTree.Actor()
        let start = try await actor.model
        #expect(start.isIdle && start.left.isIdle && start.right.isIdle)
        try await actor.send(.arm(failAt: 2))
        let after = try await actor.model
        #expect(!after.isIdle && !after.left.isIdle && after.right.isIdle)

        var machine = try _CheckedSubject<ReadinessTree>(configuredWith: .init())
        var schedule = _TurnOrder()
        var rows: [[Bool]] = []
        try MachineRun.run(&machine, input: .arm(failAt: 2), schedule: &schedule,
                           picking: _applicationPicker(), everyStep: true) { _, step in
            let model = try step._liveState
            rows.append([model.isIdle, model.left.isIdle, model.right.isIdle])
        }
        #expect(schedule.execution.inputCommitted && schedule.execution.committed == 0)
        #expect(rows == [[false, false, true]])
    }

    @Test("An enabled owner poll remains a raw turn even when it makes no move")
    func linkedOwnerKeepsSilentTurns() throws {
        typealias Machine = _CheckedSubject<LinkedOwnerPoll>
        let poll = Machine.Action._inside_self(.poll)
        let start = try Machine(configuredWith: .init())
        let request = LinkedOwnerPoll.StepInput.arm(post: false)
        let external = Machine.Action._input(request)
        #expect(external == .arm(post: false))
        #expect(LinkedOwnerPoll._stepInput(external) == request)
        #expect(LinkedOwnerPoll._stepInput(poll) == nil)
        #expect(LinkedOwnerPoll._stepInput(._inside_self(.arm(post: false))) == nil)
        #expect(try start.isIdle)
        var silent = start
        try silent.send(external)
        var armed = try silent._systemModelForStep()
        #expect(armed.armed && !armed.posted)
        #expect(throws: ModelCompositionError.unsupportedInput(LinkedOwnerPoll.self, poll)) {
            try LinkedOwnerPoll._SwiftTLASystem.perform(poll, on: &armed, choices: nil, assertions: nil)
        }
        #expect(try !silent.isIdle)
        #expect(try !silent.isEnabled(poll))
        #expect(try silent.successors().isEmpty)

        var choices: [RecordedChoice] = []
        try silent.visitOutcomes(for: nil, resuming: nil) { event in
            if case .step(let step) = event {
                #expect(step.action == poll && !step.visible)
                #expect(!step.movesActor(from: silent))
                #expect(step.successor.snapshot == silent.snapshot && step.outputs.isEmpty)
                choices.append(try #require(step.recordedBinding().choice))
            }
            return true
        }
        let script = RecordedChoice(taken: [], sizes: [], inside: 2)
        #expect(choices == [script])
        var replayed = 0
        try silent.replayOccurrence(poll, choice: script) { step in
            #expect(step.successor.snapshot == silent.snapshot && !step.visible)
            #expect(step.inside == script.inside)
            replayed += 1
            return true
        }
        #expect(replayed == 1)

        var posting = start
        try posting.step(.arm(post: true))
        let delivery = try #require(posting.wires.first?.delivery)
        #expect(LinkedOwnerPoll._stepInput(delivery) == nil)
        #expect(posting.snapshot.queues.map(\.pending.count) == [1])
        #expect(try posting.isEnabled(poll))
        try posting.step(poll)
        #expect(posting.snapshot.queues.map(\.pending.count) == [1])
        #expect(try !posting.isEnabled(poll))
        let run = try CheckerRun.run(initialMachines: [start], maximumStates: 8,
            checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { _ in }
        #expect(run.completion == .exhausted)
        #expect(run.states == 6 && run.edges == 7)
    }

    @Test("Each physical choice keeps its site and script with or without a recording")
    func equalLabelsAcrossSites() throws {
        var member = try ReadinessWitness(configuredWith: .init())
        try member.step(.arm(failAt: 2))
        let members = [SystemMemberState(member), SystemMemberState(member)]
        let start = SystemSnapshot<TwinSites>(configuration: .init(value: EmptyModelConfiguration()),
                                               owner: NetworkOwner(SerialSites(members)))
        typealias Machine = SystemSnapshot<TwinSites>
        var steps: [MachineStep<Machine>] = []
        var tapes: [RecordedChoice] = []
        try start.visitOutcomes(for: nil, resuming: nil) { event in
            if case .step(let step) = event {
                steps.append(step)
                tapes.append(try #require(step.recordedBinding().choice))
            }
            return true
        }
        let first = try #require(steps.first)
        #expect(steps.map(\.inside) == [1, 1, 2, 2])
        #expect(tapes.map(\.taken) == [[0], [1], [0], [1]])
        #expect(steps.allSatisfy { $0.action == first.action && $0.outputs.isEmpty })
        #expect(steps.allSatisfy { $0.successor.snapshot == start.snapshot })
        #expect(steps.allSatisfy { $0.visible && !$0.movesActor(from: start) })
        var child: [[Int]] = []
        try member.visitOutcomes(for: first.action, resuming: nil) { event in
            if case .step(let step) = event { child.append(try #require(step.recordedBinding().choice).taken) }
            return true
        }
        #expect(child == [[0], [1]])

        #expect(try start.successors().map(\.action) == [first.action, first.action])
        #expect(try start.successors(for: first.action).count == 2)
        let physical = steps.map(MachineStepKey<Machine>.init)
        #expect(physical.compactMap { physical.firstIndex(of: $0) } == [0, 0, 2, 2])
        for collect in [false, true] {
            var checks = ModelChecks<Machine.Property>(properties: [], checkDeadlock: false)
            checks.collectRuns = collect
            let run = try CheckerRun.validate(initialMachines: [start], maximumStates: 2,
                checking: checks.retainingGraph, stopOnViolation: false,
                stopOnReachability: false, fairness: [], retaining: true, observe: { _ in })
            #expect(run.summary.states == 1)
            #expect(run.summary.edges == 4)
            let graph = try #require(run.graph)
            #expect(graph.topology.offsets == [0, 4])
            #expect(graph.topology.targets == [1, 1, 1, 1])
            let typed = try graph.project(machine: start, starts: [start], checking: checks,
                behavior: .initialAndNext, fairness: [], summary: run.summary)
            let transitions = try #require(typed.transitions[start.snapshot])
            #expect(transitions.map(\.action) == physical.map(\.action))
            #expect(transitions.map(\.target) == physical.map(\.snapshot))
            if collect {
                let evidence = try #require(run.summary.runEvidence as? RunEvidence<Machine>)
                #expect(!evidence.incomplete)
                // A quiet self-loop is a real validation slot but no live actor turn.
                #expect(evidence.turns.isEmpty)
            } else {
                #expect(run.summary.runEvidence == nil)
            }
        }
        for (index, tape) in tapes.enumerated() {
            let n = index + 1
            var replay = try ConcreteReplay(start)
            let choice = ChoiceReceipt(slot: n, visit: n, ordinal: n, script: tape)
            #expect(try replay.confirm(from: start.snapshot, action: first.action, target: start.snapshot,
                                       ordinal: n, choice: choice, at: (n, n)))
        }

        // Hold visible source, action and target constant. Only a genuine repeat
        // has the same site, ordered batch, reply and addressed copy.
        let a = TransitionEffectObservation(1, named: "a", fields: [])
        let b = TransitionEffectObservation(2, named: "b", fields: [])
        var copy = a
        copy.copyNumber = 2
        func key(_ site: Int, _ batch: [TransitionEffectObservation],
                 _ reply: TransitionEffectObservation) -> MachineStepKey<Machine> {
            MachineStepKey(.init(action: first.action, successor: start, inside: site, outputs: batch, reply: reply))
        }
        let keys = [key(1, [a, b], a), key(2, [a, b], a), key(1, [a, b], a),
                    key(1, [b, a], a), key(1, [a, b], b), key(1, [copy, b], a)]
        #expect(keys.compactMap { keys.firstIndex(of: $0).map { $0 + 1 } } == [1, 2, 1, 4, 5, 6])
        for length in 1...4 {
            var prefix: [Int?] = []
            try start.visitOutcomes(for: first.action) { event in
                if case .step(let step) = event { prefix.append(step.inside) }
                return prefix.count < length
            }
            #expect(prefix == Array([1, 1, 2, 2].prefix(length)))
        }
    }
}

/// The sites deliberately share an action label. The root must retain the actual
/// ordered members so a change at one site cannot be mistaken for another.
struct SerialSites: _HeldFields, Sendable {
    let members: [SystemMemberState]
    let observedIdle: Bool?
    var receive: (@Sendable (ChoiceScript?) throws -> Void)?
    init(_ members: [SystemMemberState], observedIdle: Bool? = nil) {
        self.members = members
        self.observedIdle = observedIdle
    }

    static func _heldFields<Visitor: _HeldFieldVisitor<Self>>(into visitor: inout Visitor) throws(Visitor.Failure) {
        func record<M: SystemMemberMachine>(_ machine: M) throws -> TLAValue {
            let fields = try machine.formalProjection(of: machine.snapshot).entries
            return .record(TLARecord(fields.map { .init($0.token.description, $0.value) }))
        }
        try visitor.field(_nativeFormalProjectionToken(validating: "sites")!, { $0.members }) { members, sink in
            try sink.projected(.tuple(try members.map {
                if let member = $0.base { return try record(member) }
                return .tuple(try $0.copies.map { .tuple([.int($0.number), try record($0.machine)]) })
            }))
        }
    }
}

/// Generated actions normally include the member path. This manual specification
/// deliberately gives two real turns the same action to isolate the production key.
protocol AliasedSites: SystemSpecification where Model == SerialSites, Configuration == EmptyModelConfiguration,
    Action == ReadinessWitness.Action, Property == ReadinessWitness.Property, Output == Never,
    SystemEffects == NoWiredEffects {}

extension AliasedSites {
    static func _sends(_: Action) -> LinkSlots { .none }
    static func _sends(_: _OwnedTurn) -> LinkSlots { .none }
    static var _ownerFieldNames: [String] { [] }
    static var name: String { "TwinSites" }
    static var _transport: WritableKeyPath<Model, _InstalledTransport?>? { nil }
    static var members: [SystemMember<Self>] {
        ["left", "right"].map { role in
            SystemMember(ReadinessWitness.self, role: role, linked: true,
                         action: { $0 }, memberAction: { $0 }, property: { $0 })
        }
    }
    static var _links: [SystemLink] { [] }
    static func _insideAction(_: Action) -> (Int, any Hashable & Sendable)? { nil }
    static var wires: [SystemWire<Self>] { [] }
    static var handlers: [SystemHandler<Self>] { [] }
    static var _valueSymmetry: ValueSymmetryRecord? { nil }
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
    static func load(_ models: SystemModels) throws -> Model { SerialSites(models.members) }
    static func store(_ model: Model, into _: SystemModels) throws -> [SystemMemberState] { model.members }
}

private enum TwinSites: AliasedSites {
    typealias Action = ReadinessWitness.Action
    static func _visitOwnerInputs(_: Model, pools _: MemberIDPools, _: (Action) throws -> Void) throws {}
    static func _isInput(_: Action) -> Bool { false }
    static func _acceptsArguments(_: Action, on _: Model, refusals: RefusalReasons?) throws -> Bool { false }
    static func perform(_ action: Action, on _: inout Model, choices _: ChoiceScript?,
                        assertions _: _AuthoredAssertions?) throws -> TransitionEffectObservation? {
        throw ModelCompositionError.unsupportedInput(Model.self, action)
    }
    typealias Model = SerialSites
    static var _hasLinkedMembers: Bool { true }
}
