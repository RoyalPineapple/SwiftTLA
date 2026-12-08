import Testing
@testable import SwiftTLA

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
        let compilation = try syntaxSpecification(ActionConstrainedCounter.self, in: "ActionConstraintCheckingFixtures.swift")
        #expect(compilation.description.actionConstraint == "ActionConstraint")
        let bundle = try compilation.render().plusCalBundle()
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
        let bundle = try syntaxSpecification(ActionConstrainedRegisterCounter.self, in: "ActionConstraintCheckingFixtures.swift").render().plusCalBundle()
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

    @Test("A later branch evaluation failure precedes the state limit on an earlier successor")
    func finishesEnumerationBeforeDiscoveringSuccessors() throws {
        let initial = try ActionConstrainedMixedOutcomeModel.Machine.makeMachine()
        let failure = MachineActionEvaluationFailure<ActionConstrainedMixedOutcomeModel.Action>(
            action: .pick, reason: .divisionByZero)
        #expect(throws: failure) {
            try ReachabilityGraph(initialMachines: [initial], maximumStates: 1)
        }
    }

    @Test("The obsolete formal explorer refuses to omit action constraints")
    func legacyExplorerRejectsActionConstraint() throws {
        let compilation = try syntaxSpecification(ActionConstrainedCounter.self, in: "ActionConstraintCheckingFixtures.swift")
        let checker = ModelChecker(compilation: compilation,
            configuration: try .init(maximumStateLimit: 4, symmetryReduction: .disabled))
        do {
            _ = try checker.explore()
            Issue.record("The formal explorer must not claim an unconstrained graph")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .unsupportedActionConstraintEvaluation)
        }
    }
}
