import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Action-constrained checking")
struct ActionConstraintCheckingTests {
    @Test("The generated machine keeps executable successors while both native checkers exclude transitions")
    func filtersExplorationWithoutChangingExecution() throws {
        var application = try ActionConstrainedCounter.Machine.makeMachine()
        #expect(application.state.count == 0)
        try application.send(.advance)
        try application.send(.advance)
        #expect(application.state.count == 2)

        let initial = try ActionConstrainedCounter.Machine.makeMachine()
        let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 4,
            checking: .init(properties: [], checkDeadlock: true))
        #expect(Set(graph.transitions.keys.map { $0.state.count }) == [0, 1])
        #expect(graph.transitions.values.flatMap { $0 }.count == 1)
        #expect(graph.deadlockedStates.isEmpty)

        let result = try MachineValidator.run(initialMachines: [initial], maximumStates: 4,
            checking: .init(properties: [], checkDeadlock: true), stopOnViolation: false) { _ in }
        #expect(result.states == 2)
        #expect(result.edges == 1)
        #expect(!result.deadlockFound)
        if case .exhausted = result.completion {} else { Issue.record("Native checking stopped early") }
    }

    @Test("The generated TLA and TLC configuration carry the same transition bound")
    func rendersFormalActionConstraint() throws {
        let model = try compiledFixture(ActionConstrainedCounter.self, in: "ActionConstraintCheckingFixtures.swift")
        #expect(model.specification.description.actionConstraint == "ActionConstraint")
        let bundle = try model.render().plusCalBundle()
        #expect(bundle.root.tla.contains("ActionConstraint =="))
        #expect(bundle.cfg.contains("ACTION_CONSTRAINT ActionConstraint"))
    }

    @Test("An excluded successor does not become a sampled deadlock")
    func samplingStopsInconclusivelyAtConstraintBoundary() throws {
        let initial = try ActionConstrainedCounter.Machine.makeMachine()
        var generator = SystemRandomNumberGenerator()
        let result = try MachineSimulator.run(initialMachines: [initial], maximumDepth: 3,
            checking: .init(properties: [], checkDeadlock: true), using: &generator)
        guard case .inconclusive(let trace, .deadEnd) = result else {
            Issue.record("A transition excluded by ACTION_CONSTRAINT is not a deadlock")
            return
        }
        #expect(trace.map { $0.state.state.count } == [0, 1])
    }

    @Test("Action constraints share the checker run context without affecting application execution")
    func preservesRunOwnedCheckingEffects() throws {
        let initial = try ActionConstrainedRegisterCounter.Machine.makeMachine()
        var context = CheckingContext(registers: try initial.initialCheckingRegisters())
        try context.advanceLevel()
        let first = try #require(initial.successors(checking: &context).first?.machine)
        #expect(try initial.satisfiesActionConstraint(to: first, checking: &context))
        #expect(context.registers.inspections == 1)
        let second = try #require(first.successors(checking: &context).first?.machine)
        #expect(try !first.satisfiesActionConstraint(to: second, checking: &context))
        #expect(context.registers.inspections == 2)

        var application = initial
        try application.send(.advance)
        #expect(application.state.count == 1)
        let bundle = try compiledFixture(ActionConstrainedRegisterCounter.self, in: "ActionConstraintCheckingFixtures.swift").render().plusCalBundle()
        #expect(bundle.root.tla.contains("TLCSet"))
        #expect(bundle.cfg.contains("ACTION_CONSTRAINT ActionConstraint"))
    }

    @Test("An excluded transition still reports the invariant failure at its complete boundary state")
    func checksExcludedBoundaryState() throws {
        let initial = try ActionConstrainedCounter.Machine.makeMachine()
        let selected = ModelChecks<ActionConstrainedCounter.Machine.Property>(properties: [.BelowTwo], checkDeadlock: true)
        let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 4, checking: selected)
        let boundary = try #require(graph.safetyViolations.keys.first)
        #expect(boundary.state.count == 2)
        #expect(graph.safetyViolations[boundary] == [.invariant(.BelowTwo)])
        #expect(graph.transitions[boundary] == nil)
        #expect(try graph.trace(to: boundary).map { $0.state.state.count } == [0, 1, 2])

        let result = try MachineValidator.run(initialMachines: [initial], maximumStates: 4,
            checking: selected, stopOnViolation: false) { _ in }
        #expect(result.states == 2)
        #expect(result.edges == 1)
        #expect(result.violatedInvariants == [.BelowTwo])
    }

    @Test("A decisive boundary probe preserves its actual admission status and the public transition")
    func reportsDecisiveFirstStepBoundary() throws {
        typealias Machine = FirstStepBoundary.Machine
        typealias Run = Machine.ValidationScenario
        let examples: [(excludeAction: Bool, view: Run.View?, admission: NativeCounterexampleAdmission,
                        actionRejections: Int, stateRejections: Int)] = [
            (true, nil, .excludedByActionConstraint, 1, 0),
            (false, .byValue, .excludedByStateConstraint, 0, 1),
            (false, nil, .excludedByStateConstraint, 0, 1)
        ]
        for example in examples {
            let config = try FirstStepBoundary.Configuration(excludeAction: example.excludeAction)
            let scenario = Run.run("boundary", configuration: config, checking: [.AtZero], deadlock: nil, view: example.view)
            let report = try scenario.checkReport(maximumStates: 2)
            let coverage = report.coverage
            #expect(coverage.stopReason == .counterexample)
            #expect(coverage.counterexampleAdmission == example.admission)
            #expect(coverage.propertyResults[.AtZero]?.observed == .violated)
            #expect(coverage.context.traversal?.distinctStates == 1)
            #expect(coverage.context.traversal?.retainedTransitions == 0)
            #expect(coverage.context.traversal?.exclusions.actionCandidates == example.actionRejections)
            #expect(coverage.context.traversal?.exclusions.successorStateCandidates == example.stateRejections)
            guard case .counterexample(let witness) = report.outcome else {
                Issue.record("Expected an invariant finding at the first successor")
                continue
            }
            #expect(witness.admission == example.admission)
            #expect(witness.trace.map(\.state.state.value) == [0, 1])

            var application = try Machine.makeMachine(configuration: config)
            #expect(try application.isEnabled(.advance))
            try application.send(.advance)
            #expect(application.snapshot == witness.trace.last?.state)
        }
    }

    @Test("A later evaluation failure does not hide an earlier permitted transition")
    func retainsSuccessBeforeFailure() throws {
        let initial = try ActionConstrainedMixedOutcomeModel.Machine.makeMachine()
        var events: [MachineValidationEvent<ActionConstrainedMixedOutcomeModel.Machine>] = []
        let result = try MachineValidator.run(initialMachines: [initial], maximumStates: 2,
            checking: .init(properties: [], checkDeadlock: false), stopOnViolation: true) {
            events.append($0)
        }
        #expect(result.completion == .evaluationFailure(.divisionByZero))
        #expect(result.states == 2 && result.edges == 1)
        #expect(events.count == 4)
        guard events.count == 4 else { return }
        if case .edge(source: 0, action: .pick, target: 1) = events[2] {} else {
            Issue.record("The successful branch must be retained before its later failure")
        }
        if case .evaluationFailure(source: 0, action: .pick, reason: .divisionByZero) = events[3] {} else {
            Issue.record("The later branch must still report its evaluation failure")
        }
    }

    // The one search admits each successor as it is generated, as TLC does. An earlier successor that
    // exceeds the state limit therefore ends the search before a later branch of the same step is evaluated.
    @Test("An earlier successor over the state limit ends the search before a later branch's evaluation failure")
    func stateLimitOnAnEarlierSuccessorPrecedesALaterBranchFailure() throws {
        let initial = try ActionConstrainedMixedOutcomeModel.Machine.makeMachine()
        #expect(throws: ExplorationError.stateLimitExceeded(1)) {
            try ReachabilityGraph(initialMachines: [initial], maximumStates: 1)
        }
    }

    @Test("With room for the earlier successor, the later branch's evaluation failure is reported")
    func laterBranchFailureIsReportedWithinTheStateLimit() throws {
        let initial = try ActionConstrainedMixedOutcomeModel.Machine.makeMachine()
        let failure = MachineActionEvaluationFailure<ActionConstrainedMixedOutcomeModel.Action>(
            action: .pick, reason: .divisionByZero)
        #expect(throws: failure) {
            try ReachabilityGraph(initialMachines: [initial], maximumStates: 100)
        }
    }
}
