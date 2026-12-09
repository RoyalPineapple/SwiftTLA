import Testing
@testable import SwiftTLA

/// Records where the streaming search (`MachineValidator`) and the graph-keeping search
/// (`ReachabilityGraph`) agree, and exactly how they differ today.
///
/// UNCONFIRMED: this suite compiled, but no test in it has been run. Each test marks its expected
/// values as derived by reading. Remove the marks once a run confirms them.
struct SearchAgreementTests {
    // Agreement: with no limit, failure or goal involved, both searches count the same graph.
    @Test("Both searches find the same states and edges on an ordinary model")
    func ordinaryModelHasTheSameStatesAndEdges() throws {
        // UNCONFIRMED: every expected value in this test was derived by reading the searches, not by a run.
        let initial = try SearchAgreementDiamond.Machine.makeMachine()
        let checks = ModelChecks<SearchAgreementDiamond.Machine.Property>(properties: [], checkDeadlock: false)

        var stateEvents = 0
        var edgeEvents = 0
        let streamed = try MachineValidator.run(initialMachines: [initial], maximumStates: 100,
            checking: checks, stopOnViolation: false) { event in
            switch event {
            case .state: stateEvents += 1
            case .edge: edgeEvents += 1
            default: break
            }
        }
        let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 100, checking: checks)

        #expect(streamed.completion == .exhausted)
        #expect(streamed.states == 4 && stateEvents == 4)
        #expect(streamed.edges == 4 && edgeEvents == 4)
        #expect(graph.transitions.count == streamed.states)
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == streamed.edges)
        #expect(graph.initialStates.count == streamed.initialStates)
        #expect(graph.safetyViolations.isEmpty && streamed.violatedInvariants.isEmpty)
    }

    // Difference: limit on an earlier successor, violation on a later one: graph reports the violation, streaming the limit.
    @Test("A successor over the state limit hides a later violating successor only from the streaming search")
    func limitBeforeViolationAmongOneStatesSuccessors() throws {
        // UNCONFIRMED: every expected value in this test was derived by reading the searches, not by a run.
        typealias Machine = SearchAgreementLimitBeforeViolation.Machine
        let initial = try Machine.makeMachine()
        let checks = ModelChecks<Machine.Property>(properties: [.BelowTwo], checkDeadlock: false)
        #expect(try initial.successors().map(\.action) == [.stepToOne, .stepToTwo])

        var failures = 0
        #expect(throws: ExplorationError.stateLimitExceeded(1)) {
            try MachineValidator.run(initialMachines: [initial], maximumStates: 1,
                checking: checks, stopOnViolation: true) { event in
                if case .invariantFailure = event { failures += 1 }
            }
        }
        #expect(failures == 0)

        let result = try ReachabilityGraph.check(initialMachines: [initial], maximumStates: 1, checking: checks)
        guard case .counterexample(let counterexample) = result else {
            Issue.record("The graph-keeping search must stop at the violating successor")
            return
        }
        #expect(counterexample.violations == [.invariant(.BelowTwo)])
        #expect(counterexample.trace.map(\.action) == [nil, .stepToTwo])
        #expect(counterexample.trace.map(\.state.state.value) == [0, 2])

        // With room for the first successor, both searches report the violation.
        let roomy = try MachineValidator.run(initialMachines: [initial], maximumStates: 2,
            checking: checks, stopOnViolation: true) { _ in }
        #expect(roomy.completion == .decisiveViolation)
        #expect(roomy.violatedInvariants == [.BelowTwo])
        #expect(roomy.states == 2 && roomy.edges == 1)

        // Without stopping at the first violation, both searches report the limit.
        #expect(throws: ExplorationError.stateLimitExceeded(1)) {
            try MachineValidator.run(initialMachines: [initial], maximumStates: 1,
                checking: checks, stopOnViolation: false) { _ in }
        }
        #expect(throws: ExplorationError.stateLimitExceeded(1)) {
            try ReachabilityGraph(initialMachines: [initial], maximumStates: 1, checking: checks)
        }
    }

    // Difference: stopping at the first violation, only the graph search re-checks a seen state at its new level.
    @Test("Only the graph-keeping search re-checks a seen state at a later behavior length")
    func seenStateReachedAgainAtALaterLevel() throws {
        // UNCONFIRMED: every expected value in this test was derived by reading the searches, not by a run.
        typealias Machine = SearchAgreementLevelBoundedCycle.Machine
        let initial = try Machine.makeMachine()
        let checks = ModelChecks<Machine.Property>(properties: [.BeforeThirdLevel], checkDeadlock: false)

        var failures = 0
        let streamed = try MachineValidator.run(initialMachines: [initial], maximumStates: 10,
            checking: checks, stopOnViolation: true) { event in
            if case .invariantFailure = event { failures += 1 }
        }
        #expect(streamed.completion == .exhausted)
        #expect(streamed.violatedInvariants.isEmpty && failures == 0)
        #expect(streamed.states == 2 && streamed.edges == 2)
        #expect(streamed.maximumLevel == 2)

        let result = try ReachabilityGraph.check(initialMachines: [initial], maximumStates: 10, checking: checks)
        guard case .counterexample(let counterexample) = result else {
            Issue.record("The graph-keeping search must re-check the initial state at level three")
            return
        }
        #expect(counterexample.violations == [.invariant(.BeforeThirdLevel)])
        #expect(counterexample.trace.map(\.action) == [nil, .flip, .flip])
        #expect(counterexample.trace.map(\.state.state.value) == [0, 1, 0])

        // Without stopping at the first violation, neither search re-checks, and both pass.
        let exhaustive = try MachineValidator.run(initialMachines: [initial], maximumStates: 10,
            checking: checks, stopOnViolation: false) { _ in }
        let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 10, checking: checks)
        #expect(exhaustive.completion == .exhausted && exhaustive.violatedInvariants.isEmpty)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.transitions.count == 2 && exhaustive.states == 2)
    }

    // Difference: a failing step makes the graph search throw; the streaming search records it and keeps exploring.
    @Test("A failing step ends the graph-keeping search with an error and the streaming search with a summary")
    func stepEvaluationFailure() throws {
        // UNCONFIRMED: every expected value in this test was derived by reading the searches, not by a run.
        typealias Machine = SearchAgreementFailingStep.Machine
        let initial = try Machine.makeMachine()
        let checks = ModelChecks<Machine.Property>(properties: [], checkDeadlock: false)
        let thrown = MachineActionEvaluationFailure<Machine.Action>(action: .divide, reason: .divisionByZero)

        var reported: [(source: Int, action: Machine.Action, reason: NativeMachineEvaluationError)] = []
        let exhaustive = try MachineValidator.run(initialMachines: [initial], maximumStates: 10,
            checking: checks, stopOnViolation: false) { event in
            if case .evaluationFailure(let source, let action, let reason) = event {
                reported.append((source, action, reason))
            }
        }
        #expect(exhaustive.completion == .evaluationFailure(.divisionByZero))
        #expect(exhaustive.firstEvaluationFailure == .divisionByZero)
        #expect(exhaustive.states == 3 && exhaustive.edges == 3)
        #expect(reported.count == 1)
        #expect(reported.first?.source == 0 && reported.first?.action == .divide)
        #expect(reported.first?.reason == .divisionByZero)
        #expect(throws: thrown) {
            try ReachabilityGraph(initialMachines: [initial], maximumStates: 10, checking: checks)
        }

        // Stopping at the first violation: the streaming search still returns a summary.
        let decisive = try MachineValidator.run(initialMachines: [initial], maximumStates: 10,
            checking: checks, stopOnViolation: true) { _ in }
        #expect(decisive.completion == .evaluationFailure(.divisionByZero))
        // Assumes `divide`, declared first, is tried before `advance`.
        #expect(decisive.states == 1 && decisive.edges == 0)
        #expect(throws: thrown) {
            try ReachabilityGraph.check(initialMachines: [initial], maximumStates: 10, checking: checks)
        }
    }

    // Difference: the graph search keeps every state that matches a goal; the streaming search reports the first.
    @Test("The graph-keeping search keeps every goal state and the streaming search the first one")
    func reachabilityGoalMatchedByTwoStates() throws {
        // UNCONFIRMED: every expected value in this test was derived by reading the searches, not by a run.
        typealias Machine = SearchAgreementRepeatedGoal.Machine
        let initial = try Machine.makeMachine()
        let checks = ModelChecks<Machine.Property>(properties: [.Positive], checkDeadlock: false)

        var matches: [Int] = []
        let streamed = try MachineValidator.run(initialMachines: [initial], maximumStates: 10,
            checking: checks, stopOnViolation: false) { event in
            if case .reachability(.Positive, let snapshot, _, _) = event { matches.append(snapshot.state.value) }
        }
        #expect(streamed.completion == .exhausted)
        #expect(streamed.reachedProperties == [.Positive])
        #expect(streamed.states == 3 && streamed.edges == 2)
        #expect(matches == [1])

        let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 10, checking: checks)
        #expect(graph.transitions.count == 3)
        #expect(Set(try #require(graph.reachabilityTargets[.Positive]).map(\.state.value)) == [1, 2])
        // The public result names the same single witness as the streaming search.
        guard case .reached(let witness) = graph.reachabilityResults[.Positive] else {
            Issue.record("The goal is reachable")
            return
        }
        #expect(witness.state.value == 1)
    }

    // Difference: only the streaming search honours a view; `explore`, `check` and `checkReport` refuse the scenario.
    @Test("A viewed scenario runs in the streaming search and is refused by the graph-keeping entry points")
    func viewedScenario() throws {
        // UNCONFIRMED: every expected value in this test was derived by reading the searches, not by a run.
        let scenario = try #require(SearchAgreementViewedCounter.Machine.validationScenarios().first)
        #expect(scenario.usesView)

        let streamed = try scenario.runValidation(maximumStates: 10, checking: scenario.checking,
            stopOnViolation: false, stopOnReachability: false) { _ in }
        #expect(streamed.completion == .exhausted)
        #expect(streamed.states == 2 && streamed.edges == 2)

        #expect(throws: ExplorationError.viewRequiresStreamingValidation) {
            try scenario.explore(maximumStates: 10)
        }
        #expect(throws: ExplorationError.viewRequiresStreamingValidation) {
            try scenario.check(maximumStates: 10)
        }
        #expect(throws: ExplorationError.viewRequiresStreamingValidation) {
            try scenario.checkReport(maximumStates: 10)
        }

        let graph = try ReachabilityGraph(initialMachines: try scenario.initialMachines(), maximumStates: 10,
            checking: scenario.checking)
        #expect(graph.transitions.count == 3)
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 2)
    }
}
