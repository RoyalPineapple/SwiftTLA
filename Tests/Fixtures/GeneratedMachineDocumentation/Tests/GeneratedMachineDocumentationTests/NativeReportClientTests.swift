import SwiftTLA
import Testing

struct NativeReportClientTests {
    @Test("The phase VIEW checks two representatives within its declared scope")
    func viewedHistory() throws {
        let scenario = ViewedHistoryReport.byPhase
        let operatorName = try #require(scenario.selectedViewOperator)
        let report = try scenario.checkReport(maximumStates: 3)

        #expect(report.searchIdentity == .view)
        #expect(report.selectedViewOperator == operatorName)
        #expect(report.selectedViewName == "phaseKey")
        #expect(report.context.scenario?.configuredCheckingMode == .exhaustive)
        #expect(report.context.behavior == .specification)
        #expect(report.context.hasActionConstraint)
        #expect(report.startingSnapshots.map(\.state.history) == [0])
        #expect(report.maximumStates == 3)
        #expect(report.checking.properties == [.historyBelowTwo])
        #expect(report.propertyResults[.historyBelowTwo]?.expected == .satisfied)
        #expect(report.propertyResults[.historyBelowTwo]?.observed == .satisfied)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Expected the two VIEW identities to be exhausted")
            return
        }
        #expect(graph.safetyViolations.isEmpty)
        #expect(Set(graph.transitions.keys.map(\.state.history)) == [0, 1])
        #expect(report.selectionSummary == .metWithinScope)
    }

    @Test("The selected VIEW stays visible on both decisive violation and the state limit")
    func viewedEarlyStops() throws {
        let failing = ViewedHistoryReport.viewedViolation
        let limited = ViewedHistoryReport.byPhase
        let violation = try failing.checkReport(maximumStates: 3)
        let truncation = try limited.checkReport(maximumStates: 1)

        #expect(violation.searchIdentity == .view)
        #expect(violation.selectedViewOperator == failing.selectedViewOperator)
        #expect(violation.propertyResults[.historyAtZero]?.observed == .violated)
        #expect(violation.selectionSummary == .failed)
        guard case .counterexample(let witness) = violation.outcome else {
            Issue.record("Expected a violation at the second representative")
            return
        }
        #expect(witness.trace.map(\.state.state.history) == [0, 1])

        #expect(truncation.searchIdentity == .view)
        #expect(truncation.selectedViewOperator == limited.selectedViewOperator)
        let result = try #require(truncation.propertyResults[.historyBelowTwo])
        #expect(result.expected == .satisfied)
        #expect(result.observed == nil)
        #expect(truncation.selectionSummary == .undetermined)
        guard case .incomplete = truncation.outcome else {
            Issue.record("Expected a state-limit result")
            return
        }
        #expect(truncation.context.traversal?.distinctStates == 1)
        #expect(truncation.context.traversal?.retainedTransitions == 0)
    }

    @Test("The named VIEW projects only phase from the actual machine snapshots")
    func projectedIdentity() throws {
        let scenario = ViewedHistoryReport.byPhase
        var machine = try ViewedHistoryReport.Machine.makeMachine()
        let key = try #require(TLAStateProjection.Token(validating: "View"))
        var snapshots: [ViewedHistoryReport.Machine.Snapshot] = []
        var identities: [TLAValue] = []
        for level in 0...2 {
            let snapshot = machine.snapshot
            snapshots.append(snapshot)
            let projection = try scenario.formalIdentityProjection(of: snapshot, using: machine, atLevel: level)
            identities.append(try #require(projection.value(for: key)))
            if level < 2 { try machine.send(.advance) }
        }

        #expect(snapshots.map(\.state.history) == [0, 1, 2])
        #expect(snapshots[0] != snapshots[2])
        #expect(identities == [.int(0), .int(1), .int(0)])
    }

    @Test("The authored name of a selected VIEW survives a state limit")
    func namedViewScope() throws {
        let scenario = ViewedHistoryReport.Machine.ValidationScenario.run("named", checking: [.historyBelowTwo],
            deadlock: nil, view: .phaseKey)
        let report = try scenario.checkReport(maximumStates: 1)
        #expect(report.selectedViewName == "phaseKey")
        #expect(report.selectedViewOperator == scenario.selectedViewOperator)
        #expect(report.searchIdentity == .view)
        #expect(report.context.traversal?.identity == .view)
        #expect(report.context.startingSelection == .configuredCandidates)
        guard case .incomplete = report.outcome else {
            Issue.record("Expected a state-limit result")
            return
        }
    }

    @Test("A public report counts candidates excluded by each constraint at the actual traversal boundary")
    func constraintScope() throws {
        let scenario = ConstraintReport.Machine.ValidationScenario.run("constraintScope", checking: [], deadlock: nil)
        let report = try scenario.checkReport(maximumStates: 1)
        #expect(report.startingSnapshots.map(\.state.value) == [0, 1])
        #expect(report.context.hasStateConstraint == true)
        #expect(report.context.hasActionConstraint)
        let traversal = try #require(report.context.traversal)
        #expect(traversal.initialIdentities == 1)
        #expect(traversal.distinctStates == 1)
        #expect(traversal.retainedTransitions == 0)
        #expect(traversal.exclusions.initialStateCandidates == 1)
        #expect(traversal.exclusions.successorStateCandidates == 1)
        #expect(traversal.exclusions.actionCandidates == 1)
        guard case .exhausted = report.outcome else {
            Issue.record("The two excluded successors consume no state budget")
            return
        }

        let simulation = ConstraintReport.Machine.ValidationScenario.run("sampleConstraints", checking: [], deadlock: nil,
            checkingMode: .simulation(traces: 1, maximumDepth: 1))
        var generator = SystemRandomNumberGenerator()
        let sample = try simulation.simulationReport(using: &generator)
        #expect(sample.hasStateConstraint == true)
        #expect(sample.hasActionConstraint)
        #expect(sample.exclusions.initialStateCandidates == 1)
        #expect(sample.exclusions.successorStateCandidates == 1)
        #expect(sample.exclusions.actionCandidates == 1)
        guard case .inconclusive(_, .deadEnd) = sample.outcome else {
            Issue.record("Expected the sample to stop at the two excluded successors")
            return
        }
    }

    @Test("The full search finds the history violation and compares it with the expectation", arguments: [false, true])
    func fullHistory(expectsViolation: Bool) throws {
        typealias Machine = ViewedHistoryReport.Machine
        let checked: Set<Machine.Property> = expectsViolation ? [] : [.historyBelowTwo]
        let expectedViolations: Set<Machine.Property> = expectsViolation ? [.historyBelowTwo] : []
        let scenario = Machine.ValidationScenario.run("fullHistory", checking: checked,
            expectingViolations: expectedViolations, deadlock: nil)
        let report = try scenario.checkReport(maximumStates: 3)

        #expect(report.searchIdentity == .fullSnapshot)
        #expect(report.selectedViewOperator == nil)
        #expect(report.selectedViewName == nil)
        #expect(report.checking.properties == [.historyBelowTwo])
        #expect(report.propertyResults[.historyBelowTwo]?.expected == (expectsViolation ? .violated : .satisfied))
        #expect(report.propertyResults[.historyBelowTwo]?.observed == .violated)
        guard case .counterexample(let witness) = report.outcome else {
            Issue.record("Expected the full search to find history 2")
            return
        }
        #expect(witness.violations == [.invariant(.historyBelowTwo)])
        #expect(witness.trace.map(\.action) == [nil, .advance, .advance])
        #expect(witness.trace.map(\.state.state.history) == [0, 1, 2])
        #expect(report.selectionSummary == (expectsViolation ? .metWithinScope : .failed))
    }

    @Test("The clock exhausts with a valid range and a failed midnight rollover")
    func brokenMidnight() throws {
        let scenario = BrokenMidnightReport.midnight
        let report = try scenario.checkReport(maximumStates: 3)
        #expect(report.searchIdentity == .fullSnapshot)
        #expect(!report.context.hasActionConstraint)
        #expect(report.checking.properties == [.validTime])
        #expect(report.propertyResults[.validTime]?.expected == .satisfied)
        #expect(report.propertyResults[.validTime]?.observed == .satisfied)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Expected the two clock states to be exhausted")
            return
        }
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.transitions.count == 2)
        let start = try #require(graph.initialStates.first)
        #expect(start.state == .init(hour: 23, minute: 59, second: 59))
        let edges = try #require(graph.transitions[start])
        let tick = try #require(edges.first)
        #expect(edges.count == 1 && tick.action == .tick)
        #expect(tick.target.state == .init(hour: 23, minute: 0, second: 0))
        #expect(report.publicActions.map(\.name) == ["midnightRollover"])
        #expect(report.publicActions.map(\.verdict) == [.failed])
        #expect(report.selectionSummary == .failed)

        let truncated = try scenario.checkReport(maximumStates: 1)
        guard case .incomplete = truncated.outcome else {
            Issue.record("Expected the state limit to leave the range check undetermined")
            return
        }
        #expect(truncated.propertyResults[.validTime]?.observed == nil)
        #expect(truncated.publicActions.map(\.verdict) == [.failed])
        #expect(truncated.selectionSummary == .failed)
    }

    @Test("A public graph report with no selected requirements makes no claim")
    func emptySelection() throws {
        let report = try ViewedHistoryReport.Machine.makeMachine()
            .checkReport(properties: [], checkDeadlock: false, maximumStates: 3)
        guard case .exhausted = report.outcome else {
            Issue.record("Expected the full search to exhaust three states")
            return
        }
        #expect(report.searchIdentity == .fullSnapshot)
        #expect(report.propertyResults.isEmpty)
        #expect(report.deadlockResult == nil)
        #expect(report.postconditionResult == nil)
        #expect(report.publicActions.isEmpty)
        #expect(report.selectionSummary == .noRequirements)
    }

    @Test("One public client distinguishes a decisive graph result, a truncated search and a sample")
    func graphContextOnSimulationScenario() throws {
        typealias Machine = ViewedHistoryReport.Machine
        let scenario = Machine.ValidationScenario.run("sample", checking: [.historyBelowTwo], deadlock: nil,
            checkingMode: .simulation(traces: 3, maximumDepth: 1), behavior: .initialAndNext)
        let report = try scenario.checkReport(maximumStates: 3)

        #expect(report.context.scenario?.configuredCheckingMode == .simulation(traces: 3, maximumDepth: 1))
        #expect(report.context.startingSelection == .configuredCandidates)
        #expect(report.context.behavior == .initialAndNext)
        #expect(report.context.fairnessResolution == .notRequested)
        #expect(report.maximumStates == 3)
        #expect(report.effectiveFairness == nil)
        guard case .counterexample(let witness) = report.outcome else {
            Issue.record("Expected the graph to reach history 2 beyond the configured sample depth")
            return
        }
        #expect(witness.trace.map(\.state.state.history) == [0, 1, 2])

        let truncated = try scenario.checkReport(maximumStates: 1)
        guard case .incomplete = truncated.outcome else {
            Issue.record("Expected the graph search to exceed one state")
            return
        }
        #expect(truncated.maximumStates == 1)
        #expect(truncated.selectionSummary == .undetermined)

        var generator = SystemRandomNumberGenerator()
        let sample = try scenario.simulationReport(using: &generator)

        #expect(sample.maximumTraces == 3)
        #expect(sample.maximumDepth == 1)
        #expect(sample.completedTraces == 3)
        #expect(sample.startingSelection == .configuredCandidates)
        #expect(sample.behavior == .initialAndNext)
        #expect(sample.checking.properties == [.historyBelowTwo])
        #expect(sample.startingSnapshots.map(\.state.history) == [0])
        #expect(sample.suppliedFairness.isEmpty)
        guard case .inconclusive(let trace, let reason) = sample.outcome else {
            Issue.record("Expected the one-step sample to end before history 2")
            return
        }
        #expect(reason == .maximumDepth)
        #expect(trace.map(\.state.state.history) == [0, 1])

        let deeper = Machine.ValidationScenario.run("deeper", checking: [.historyBelowTwo], deadlock: nil,
            checkingMode: .simulation(traces: 3, maximumDepth: 2), behavior: .initialAndNext, view: .phaseKey)
        let decisive = try deeper.simulationReport(using: &generator)
        #expect(decisive.maximumTraces == 3)
        #expect(decisive.completedTraces == 1)
        #expect(decisive.configuredViewName == "phaseKey")
        #expect(decisive.configuredViewOperator == deeper.selectedViewOperator)
        guard case .counterexample(let sampleWitness) = decisive.outcome else {
            Issue.record("Expected the first two-step sample to find history 2")
            return
        }
        #expect(sampleWitness.trace.map(\.state.state.history) == [0, 1, 2])
    }
}
