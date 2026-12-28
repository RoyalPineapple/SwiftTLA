import Testing
@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLACompiler

/// `CheckerRun` is the one exhaustive search. `ReachabilityGraph`, `check`, `checkReport` and
/// `explore` keep a graph from its events. These tests pin, against hand-written values, the
/// behaviours where the graph-keeping search of before differed, and that the author routes and the
/// streaming search see the same graph.
struct SearchAgreementTests {
    private struct CollidingIdentity: Hashable, Sendable {
        let value: Int
        func hash(into hasher: inout Hasher) { hasher.combine(0) }
    }

    private typealias Counter = HashCollisionCounter.Machine

    private func searchCounter<Identity: Hashable & Sendable>(
        _ comparison: NativeStateComparison?, generatedView: Bool = false, keepsEvidence: Bool = false,
        identity: @escaping (Counter) -> Identity
    ) throws -> (summary: MachineValidationSummary<Counter.Property>, values: [Int], failure: Int?) {
        let start = try Counter.makeMachine()
        var checking = ModelChecks<Counter.Property>(properties: [.BelowTwo], checkDeadlock: false, stateComparison: comparison)
        checking.capturesIdentityEvidence = keepsEvidence
        var values: [Int] = []
        var failure: Int?
        let summary = try CheckerRun.run(
            initialMachines: [start, start], maximumStates: 3, checking: checking,
            stopOnViolation: true, identity: { machine, _ in identity(machine) }, _generatedView: generatedView
        ) { event in
            switch event {
            case .state(_, let snapshot, _, _, _): values.append(snapshot.state.value)
            case .invariantFailure(.BelowTwo, let snapshot, _, _): failure = snapshot.state.value
            default: break
            }
        }
        return (summary, values, failure)
    }

    // Swift lets `hash(into:)` hash less than `==` compares, so only an identity SwiftTLA generated may be fingerprinted.
    @Test("A caller's own identity is compared exactly whatever comparison is asked for, so a weak hash misses nothing",
          arguments: [nil, NativeStateComparison.exact, .fingerprint64])
    func callerIdentityStaysExact(_ comparison: NativeStateComparison?) throws {
        let result = try searchCounter(comparison) { CollidingIdentity(value: $0.state.value) }
        #expect(result.summary.searchIdentity == .view)
        #expect(result.summary.stateComparison == .exact)
        #expect(result.values == [0, 1])
        #expect(result.failure == 2)
        #expect(result.summary.violatedInvariants == [.BelowTwo])
    }

    @Test("A generated VIEW is fingerprinted, so colliding fingerprints merge different VIEW values")
    func generatedViewIsFingerprinted() throws {
        let result = try searchCounter(nil, generatedView: true) { CollidingIdentity(value: $0.state.value) }
        #expect(result.summary.stateComparison == .fingerprint64)
        #expect(result.values == [0])
        // A streaming search keeps no VIEW values to compare, so it cannot say whether a hit was a collision.
        #expect(result.summary.fingerprintOmittedSnapshots == nil)
    }

    @Test("A kept VIEW value tells a fingerprint collision from two snapshots that share a VIEW")
    func viewCollisionIsDetected() throws {
        let colliding = try searchCounter(nil, generatedView: true, keepsEvidence: true) {
            CollidingIdentity(value: $0.state.value)
        }
        #expect(colliding.summary.stateComparison == .fingerprint64)
        #expect(colliding.summary.fingerprintOmittedSnapshots == true)

        // Every state has the same VIEW value: the merges are the VIEW's, not collisions.
        let shared = try searchCounter(nil, generatedView: true, keepsEvidence: true) { _ in CollidingIdentity(value: 0) }
        #expect(shared.summary.stateComparison == .fingerprint64)
        #expect(shared.values == [0])
        #expect(shared.summary.fingerprintOmittedSnapshots == false)
    }

    @Test("Fingerprints of a generated VIEW tell 2,048 values apart, as exact comparison does",
          arguments: [NativeStateComparison.exact, .fingerprint64])
    func fingerprintWidth(_ comparison: NativeStateComparison) throws {
        let start = try WideCounter.Machine.makeMachine()
        let summary = try CheckerRun.run(
            initialMachines: [start], maximumStates: 4_096,
            checking: .init(properties: [], checkDeadlock: false, stateComparison: comparison),
            stopOnViolation: false, identity: { machine, _ in machine.state.value }, _generatedView: true
        ) { _ in }
        #expect(summary.stateComparison == comparison)
        #expect(summary.completion == .exhausted)
        #expect(summary.states == 2_048)
    }

    @Test("The retained graph has exactly the states and edges the search reports")
    func ordinaryModelHasTheSameStatesAndEdges() throws {
        let initial = try SearchAgreementDiamond.Machine.makeMachine()
        let checks = ModelChecks<SearchAgreementDiamond.Machine.Property>(properties: [], checkDeadlock: false)

        var stateEvents = 0
        var edgeEvents = 0
        let streamed = try CheckerRun.run(initialMachines: [initial], maximumStates: 100,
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

    private func expectEarlierFailure<Machine: StateMachine>(_ initial: Machine, action: Machine.Action) throws {
        let checks = ModelChecks<Machine.Property>(properties: [], checkDeadlock: false)
        let failure = MachineActionEvaluationFailure(action: action, reason: .divisionByZero)
        #expect(throws: failure) {
            try initial.checkReport(properties: [], checkDeadlock: false, maximumStates: 1)
        }

        for (limit, expectedEvents) in [(1, ["initial", "failure"]), (2, ["initial", "successor", "edge", "failure"])] {
            var events: [String] = []
            let summary = try CheckerRun.run(initialMachines: [initial], maximumStates: limit,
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

        for limit in [1, 2] {
            var observed: [MachineActionEvaluationFailure<Machine.Action>] = []
            let summary = try CheckerRun.run(initialMachines: [initial], maximumStates: limit,
                checking: checks, stopOnViolation: false) { event in
                if case .evaluationFailure(_, let action, let reason) = event {
                    observed.append(.init(action: action, reason: reason))
                }
            }
            #expect(summary.completion == .evaluationFailure(.divisionByZero))
            #expect(summary.states == limit)
            #expect(summary.edges == limit - 1)
            #expect(observed == [failure])
        }
    }

    // The graph keeps every state that matches a goal; the result names the first one found.
    @Test("The graph keeps every goal state and names the first one found")
    func reachabilityGoalMatchedByTwoStates() throws {
        typealias Machine = SearchAgreementRepeatedGoal.Machine
        let initial = try Machine.makeMachine()
        let checks = ModelChecks<Machine.Property>(properties: [.Positive], checkDeadlock: false)

        var matches: [Int] = []
        let streamed = try CheckerRun.run(initialMachines: [initial], maximumStates: 10,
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
        let scenario = try #require(SearchAgreementViewedCounter.scenarios().first)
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
            var scope = report.description.split(separator: "\n").dropFirst().prefix(5).map(String.init)
            // The report states the chance that two stored VIEW fingerprints are equal.
            let odds = scope.count > 2 ? scope.remove(at: 2) : ""
            #expect(odds.hasPrefix("Fingerprint collision odds · about "))
            #expect(odds.contains(" stored identities share a fingerprint (assuming uniform independent 64-bit hashes"))
            #expect(scope == [
                "Search identity · VIEW",
                "State comparison · 64-bit fingerprints",
                "Different complete snapshots may share this identity. Checks are scoped to retained representatives.",
                "Invariants and reachability also check applicable constraint boundaries.",
            ])
        }
        let scenarios = try SearchAgreementViewedInvariants.scenarios()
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
