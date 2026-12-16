import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// `MachineValidator` is the one exhaustive search. `ReachabilityGraph`, `check`, `checkReport` and
/// `explore` keep a graph from its events. These tests pin, against hand-written values, the
/// behaviours where the graph-keeping search of before differed, and that the author routes and the
/// streaming search see the same graph.
struct SearchAgreementTests {
    private struct CollidingIdentity: Hashable, Sendable {
        let value: Int
        func hash(into hasher: inout Hasher) { hasher.combine(0) }
    }

    @Test("Colliding caller identities preserve the path to the first invariant failure")
    func constantHashIdentity() throws {
        typealias Machine = HashCollisionCounter.Machine
        let start = try Machine.makeMachine()
        var values: [Int] = []
        var failure: Int?
        let result = try MachineValidator.run(
            initialMachines: [start, start], maximumStates: 3,
            checking: .init(properties: [.BelowTwo], checkDeadlock: false, stateComparison: .fingerprint64),
            stopOnViolation: true, identity: { CollidingIdentity(value: $0.state.value) }
        ) { event in
            switch event {
            case .state(_, let snapshot, _, _, _): values.append(snapshot.state.value)
            case .invariantFailure(.BelowTwo, let snapshot, _, _): failure = snapshot.state.value
            default: break
            }
        }
        #expect(result.searchIdentity == .view)
        #expect(result.stateComparison == .exact)
        #expect(values == [0, 1])
        #expect(failure == 2)
        #expect(result.violatedInvariants == [.BelowTwo])
    }

    @Test("The retained graph has exactly the states and edges the search reports")
    func ordinaryModelHasTheSameStatesAndEdges() throws {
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
        #expect(graph.transitions.count == 4)
        #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 4)
        #expect(graph.initialStates.count == 1 && streamed.initialStates == 1)
        #expect(graph.safetyViolations.isEmpty && streamed.violatedInvariants.isEmpty)
    }

    // Successors are admitted in generated order, each checked and then counted against the budget,
    // as TLC checks each new successor when it generates it. The budget is reached before the
    // violating second successor is generated.
    @Test("A successor over the state limit ends the check before a later violating successor")
    func limitBeforeViolationAmongOneStatesSuccessors() throws {
        typealias Machine = SearchAgreementLimitBeforeViolation.Machine
        let initial = try Machine.makeMachine()
        let checks = ModelChecks<Machine.Property>(properties: [.BelowTwo], checkDeadlock: false)
        #expect(try initial.successors().map(\.action) == [.stepToOne, .stepToTwo])

        #expect(throws: ExplorationError.stateLimitExceeded(1)) {
            try ReachabilityGraph.check(initialMachines: [initial], maximumStates: 1, checking: checks)
        }
        #expect(throws: ExplorationError.stateLimitExceeded(1)) {
            try ReachabilityGraph(initialMachines: [initial], maximumStates: 1, checking: checks)
        }
        let report = try initial.checkReport(properties: [.BelowTwo], checkDeadlock: false, maximumStates: 1)
        #expect(report.searchIdentity == .fullSnapshot)
        #expect(report.description.hasPrefix("Search identity · full snapshot\n"))
        guard case .incomplete = report.outcome else {
            Issue.record("The report must stop at the state limit")
            return
        }

        // With room for the first successor, the check reports the violation.
        guard case .counterexample(let counterexample) = try ReachabilityGraph.check(
            initialMachines: [initial], maximumStates: 2, checking: checks) else {
            Issue.record("The check must stop at the violating successor")
            return
        }
        #expect(counterexample.violations == [.invariant(.BelowTwo)])
        #expect(counterexample.trace.map(\.action) == [nil, .stepToTwo])
        #expect(counterexample.trace.map(\.state.state.value) == [0, 2])
    }

    // Like TLC, the search checks invariants of a state once, when it is first found. A state found
    // again at a later behavior length is not checked again.
    @Test("A state found again at a later behavior length is not checked again")
    func seenStateReachedAgainAtALaterLevel() throws {
        typealias Machine = SearchAgreementLevelBoundedCycle.Machine
        let initial = try Machine.makeMachine()
        let checks = ModelChecks<Machine.Property>(properties: [.BeforeThirdLevel], checkDeadlock: false)

        guard case .exhausted(let graph) = try ReachabilityGraph.check(initialMachines: [initial],
            maximumStates: 10, checking: checks) else {
            Issue.record("No state is new at behavior length three")
            return
        }
        #expect(graph.transitions.count == 2)
        #expect(graph.safetyViolations.isEmpty)

        let exhaustive = try ReachabilityGraph(initialMachines: [initial], maximumStates: 10, checking: checks)
        #expect(exhaustive.safetyViolations.isEmpty)
        #expect(exhaustive.transitions.count == 2)
    }

    @Test("A reached alternative failure survives the state limit on a later successful sibling")
    func stateLimitPreservesEarlierAlternativeFailure() throws {
        try expectEarlierFailure(EitherBranchDivisionFailureModel.Machine.makeMachine(), action: .pick)
        try expectEarlierFailure(MixedCandidateDivisionFailureModel.Machine.makeMachine(), action: .pick)
    }

    private func expectEarlierFailure<Machine: StateMachine>(_ initial: Machine, action: Machine.Action) throws {
        let checks = ModelChecks<Machine.Property>(properties: [], checkDeadlock: false)
        let failure = MachineActionEvaluationFailure(action: action, reason: .divisionByZero)
        #expect(throws: failure) {
            try initial.checkReport(properties: [], checkDeadlock: false, maximumStates: 1)
        }

        for (limit, expectedEvents) in [(1, ["initial", "failure"]), (2, ["initial", "successor", "edge", "failure"])] {
            var events: [String] = []
            let summary = try MachineValidator.run(initialMachines: [initial], maximumStates: limit,
                checking: checks, stopOnViolation: true) { event in
                switch event {
                case .state(_, _, let initial, _, _): events.append(initial ? "initial" : "successor")
                case .edge: events.append("edge")
                case .evaluationFailure(let source, let failedAction, let reason):
                    #expect(source == 0 && failedAction == action && reason == .divisionByZero)
                    events.append("failure")
                case .deadlock, .invariantFailure, .temporalSafetyProbeFailure, .reachability:
                    Issue.record("Unexpected event: \(event)")
                }
            }
            #expect(summary.completion == .evaluationFailure(.divisionByZero))
            #expect(summary.firstEvaluationFailure == .divisionByZero)
            #expect(events == expectedEvents)
        }

        var observed: [MachineActionEvaluationFailure<Machine.Action>] = []
        #expect(throws: ExplorationError.stateLimitExceeded(1)) {
            try MachineValidator.run(initialMachines: [initial], maximumStates: 1,
                checking: checks, stopOnViolation: false) { event in
                if case .evaluationFailure(_, let action, let reason) = event {
                    observed.append(.init(action: action, reason: reason))
                }
            }
        }
        #expect(observed == [failure])
    }

    @Test("A state limit still stops before an unevaluated failing alternative")
    func stateLimitDoesNotReachLaterFailure() throws {
        let initial = try SendCandidateOrderModel.Machine.makeMachine()
        let report = try initial.checkReport(properties: [], checkDeadlock: false, maximumStates: 1)
        guard case .incomplete = report.outcome else {
            Issue.record("Expected the state limit before the later division by zero")
            return
        }
    }

    // A failing step ends the check with the error the step throws. The streaming search, which
    // does not keep a graph, records it and goes on.
    @Test("A failing step ends the check with the step's error")
    func stepEvaluationFailure() throws {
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

        let decisive = try MachineValidator.run(initialMachines: [initial], maximumStates: 10,
            checking: checks, stopOnViolation: true) { _ in }
        #expect(decisive.completion == .evaluationFailure(.divisionByZero))
        #expect(decisive.states == 1 && decisive.edges == 0)
        #expect(throws: thrown) {
            try ReachabilityGraph.check(initialMachines: [initial], maximumStates: 10, checking: checks)
        }
        // The graph-keeping run stops at the failure even when the budget would end a longer run.
        #expect(throws: thrown) {
            try ReachabilityGraph(initialMachines: [initial], maximumStates: 1, checking: checks)
        }
    }

    // The graph keeps every state that matches a goal; the result names the first one found.
    @Test("The graph keeps every goal state and names the first one found")
    func reachabilityGoalMatchedByTwoStates() throws {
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
        guard case .reached(let witness) = graph.reachabilityResults[.Positive] else {
            Issue.record("The goal is reachable")
            return
        }
        #expect(witness.state.value == 1)
        #expect(try graph.trace(to: witness).map(\.state.state.value) == [0, 1])
    }

    @Test("explore, check and checkReport honour a scenario's VIEW")
    func viewedScenario() throws {
        let scenario = try #require(SearchAgreementViewedCounter.Machine.validationScenarios().first)
        #expect(scenario.usesView)

        let streamed = try scenario.runValidation(maximumStates: 10, checking: scenario.checking,
            stopOnViolation: false, stopOnReachability: false) { _ in }
        #expect(streamed.completion == .exhausted)
        #expect(streamed.states == 2 && streamed.edges == 2)

        let explored = try scenario.explore(maximumStates: 10)
        #expect(explored.transitions.count == 2)
        #expect(explored.transitions.values.reduce(0) { $0 + $1.count } == 2)
        #expect(explored.states.map(\.state.history) == [0, 1])
        guard case .exhausted(let checked) = try scenario.check(maximumStates: 10) else {
            Issue.record("The viewed scenario has nothing to violate")
            return
        }
        #expect(checked.transitions.count == 2)
        guard case .exhausted = try scenario.checkReport(maximumStates: 10).outcome else {
            Issue.record("The viewed scenario has nothing to violate")
            return
        }

        // Without the scenario there is no VIEW: three complete states.
        let complete = try ReachabilityGraph(initialMachines: try scenario.initialMachines(), maximumStates: 10,
            checking: scenario.checking)
        #expect(complete.transitions.count == 3)
        #expect(complete.transitions.values.reduce(0) { $0 + $1.count } == 2)
    }

    @Test("check and checkReport find a violation in a viewed state and none in a merged one")
    func viewedInvariants() throws {
        typealias Machine = SearchAgreementViewedInvariants.Machine
        func expectViewScope(_ report: CheckReport<Machine>) {
            #expect(report.searchIdentity == .view)
            let scope = report.description.split(separator: "\n").dropFirst().prefix(4).map(String.init)
            #expect(scope == [
                "Search identity · VIEW",
                "State comparison · exact equality",
                "Different complete snapshots may share this identity. Checks are scoped to retained representatives.",
                "Invariants and reachability also check applicable constraint boundaries.",
            ])
        }
        let scenarios = try Machine.validationScenarios()
        let merged = try #require(scenarios.first { $0.name == "merged" })
        let separate = try #require(scenarios.first { $0.name == "separate" })
        #expect(merged.usesView && separate.usesView)
        let mergedViewOperator = try #require(merged.selectedViewOperator)
        let separateViewOperator = try #require(separate.selectedViewOperator)

        // (0, 2) has the view of (0, 0), so it is never checked.
        guard case .exhausted(let graph) = try merged.check(maximumStates: 10) else {
            Issue.record("The state that breaks historyBelowTwo is merged into the initial state")
            return
        }
        #expect(graph.transitions.count == 2)
        #expect(graph.safetyViolations.isEmpty)
        let mergedReport = try merged.checkReport(maximumStates: 10)
        expectViewScope(mergedReport)
        #expect(mergedReport.selectedViewOperator == mergedViewOperator)
        #expect(mergedReport.description.contains("VIEW operator · \(mergedViewOperator)"))
        guard case .exhausted = mergedReport.outcome else {
            Issue.record("Only the reduced search exhausts without a violation")
            return
        }
        #expect(mergedReport.description.contains("Search exhausted"))
        #expect(mergedReport.description.contains("historyBelowTwo  HELD in every checked state"))

        let incomplete = try merged.checkReport(maximumStates: 1)
        expectViewScope(incomplete)
        #expect(incomplete.selectedViewOperator == mergedViewOperator)
        #expect(incomplete.description.contains("VIEW operator · \(mergedViewOperator)"))
        guard case .incomplete = incomplete.outcome else {
            Issue.record("The VIEW search exceeds the one-state limit")
            return
        }
        #expect(incomplete.description.contains("historyBelowTwo  UNDETERMINED · state limit"))

        // The same checks without the VIEW reach (0, 2).
        let initialMachines = try merged.initialMachines()
        guard case .counterexample(let complete) = try ReachabilityGraph.check(
            initialMachines: initialMachines, maximumStates: 10, checking: merged.checking) else {
            Issue.record("Without the VIEW the third state is checked")
            return
        }
        #expect(complete.violations == [.invariant(.historyBelowTwo)])
        #expect(complete.trace.map(\.action) == [nil, .advance, .advance])
        #expect(complete.trace.map(\.state.state.history) == [0, 1, 2])
        let initial = try #require(initialMachines.first)
        let fullReport = try initial.checkReport(properties: merged.checking.properties,
            checkDeadlock: merged.checking.checkDeadlock, maximumStates: 10)
        #expect(fullReport.searchIdentity == .fullSnapshot)
        #expect(fullReport.selectedViewOperator == nil)
        #expect(fullReport.description.hasPrefix("Search identity · full snapshot\n"))
        guard case .counterexample(let fullWitness) = fullReport.outcome else {
            Issue.record("Full snapshot identity exposes the hidden history violation")
            return
        }
        #expect(fullWitness.violations == complete.violations)
        #expect(fullWitness.trace.map(\.state.state.history) == [0, 1, 2])
        #expect(fullReport.description.contains("historyBelowTwo  VIOLATED"))

        guard case .counterexample(let counterexample) = try separate.check(maximumStates: 10) else {
            Issue.record("phaseStaysZero breaks in the second view state")
            return
        }
        #expect(counterexample.violations == [.invariant(.phaseStaysZero)])
        #expect(counterexample.trace.map(\.action) == [nil, .advance])
        #expect(counterexample.trace.map(\.state.state.phase) == [0, 1])
        let separateReport = try separate.checkReport(maximumStates: 10)
        expectViewScope(separateReport)
        #expect(separateReport.selectedViewOperator == separateViewOperator)
        #expect(separateReport.description.contains("VIEW operator · \(separateViewOperator)"))
        guard case .counterexample(let reported) = separateReport.outcome else {
            Issue.record("The report must show the counterexample")
            return
        }
        #expect(reported.trace.map(\.state.state.phase) == [0, 1])
        #expect(separateReport.description.contains("COUNTEREXAMPLE"))
        #expect(separateReport.description.contains("phaseStaysZero  VIOLATED"))
    }
}
