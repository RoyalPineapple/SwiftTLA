import SwiftTLACheckedModel
import SwiftTLAExport
import Testing
@_spi(Checking) @testable import SwiftTLA

@Suite("Action-constrained checking")
struct ActionConstraintCheckingTests {
    @Test("The generated machine keeps executable successors while both native checkers exclude transitions")
    func filtersExplorationWithoutChangingExecution() throws {
        var application = try ActionConstrainedCounter.Machine.makeMachine()
        #expect(application.state.count == 0)
        try application.step(.advance)
        try application.step(.advance)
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
        let turn = try CheckedTurn(machine: ActionConstrainedCounter.Machine.self, in: "ActionConstraintCheckingFixtures.swift")
        let constraints = turn.checked.claims.filter { $0.role == .actionConstraint }
        #expect(constraints.map(\.name.tla) == ["ActionConstraint"])
        #expect(ActionConstrainedCounter.Machine.actionConstraintNames == ["ActionConstraint"])
        #expect(turn.exported.checks.actionConstraints.map(\.text) == ["ActionConstraint"])
        #expect(try turn.definition("ActionConstraint") == "count' <= 1")
        #expect(turn.bundle.cfg.contains("ACTION_CONSTRAINT ActionConstraint"))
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
        typealias Run = CheckRequest<Machine>
        let examples: [(excludeAction: Bool, view: String?, admission: NativeCounterexampleAdmission,
                        actionRejections: Int, stateRejections: Int)] = [
            (true, nil, .excludedByActionConstraint, 1, 0),
            (false, "byValue", .excludedByStateConstraint, 0, 1),
            (false, nil, .excludedByStateConstraint, 0, 1)
        ]
        for example in examples {
            let config = FirstStepBoundary.Configuration(excludeAction: example.excludeAction)
            let scenario = Run("boundary", configuration: config, checking: [.AtZero], deadlock: nil, view: example.view)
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
            try application.step(.advance)
            #expect(application.snapshot == witness.trace.last?.state)
        }
    }

    // Without an action constraint the one search admits each successor as it is generated, as TLC does. An earlier
    // successor that exceeds the state limit therefore ends the search before a later branch of the same step is evaluated.
    @Test("An earlier successor over the state limit ends the search before a later branch traps")
    func stateLimitOnAnEarlierSuccessorPrecedesALaterBranchTrap() throws {
        let initial = try MixedOutcomeModel.Machine.makeMachine()
        #expect(throws: ExplorationError.stateLimitExceeded(1)) {
            try ReachabilityGraph(initialMachines: [initial], maximumStates: 1)
        }
    }

    #if os(macOS) || os(Linux)
    @Test("With room for the earlier successor, the later branch's division by zero stops the process")
    func laterBranchTrapStopsTheProcess() async {
        await #expect(processExitsWith: .failure) {
            // A thrown error returns normally, so only a stop of the process fails the child.
            _ = try? ReachabilityGraph(initialMachines: [ActionConstrainedMixedOutcomeModel.Machine.makeMachine()], maximumStates: 100)
        }
    }

    // With an action constraint the search collects every outcome of a step before it admits any, so the state limit
    // cannot end the search first: the later branch's division by zero stops the process even with room for one state.
    @Test("With an action constraint, the later branch traps before the state limit is seen")
    func constrainedSearchEvaluatesEveryBranchBeforeTheStateLimit() async {
        await #expect(processExitsWith: .failure) {
            // A thrown error returns normally, so only a stop of the process fails the child.
            _ = try? ReachabilityGraph(initialMachines: [ActionConstrainedMixedOutcomeModel.Machine.makeMachine()], maximumStates: 1)
        }
    }
    #endif
}
