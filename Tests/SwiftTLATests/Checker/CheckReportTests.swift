import SwiftTLA
import Testing
import UpstreamParity

struct CheckReportTests {
    @Test("An exhausted search without requirements makes no claim")
    func emptySelection() throws {
        let report = try SearchAgreementDiamond.Machine.makeMachine()
            .checkReport(properties: [], checkDeadlock: false, maximumStates: 10)
        guard case .exhausted = report.outcome else {
            Issue.record("\(report)")
            return
        }
        #expect(report.selectionSummary == .noRequirements)
        #expect(report.context.scenario == nil)
        #expect(report.context.startingSelection == .currentSnapshot)
        #expect(report.context.behavior == .specification)
        #expect(report.description.contains("Selected requirements · NONE"))
    }

    @Test("A state-limit report keeps the actual behavior and supplied starts")
    func incompleteScope() throws {
        let scenario = ReachabilityCounter.Machine.ValidationScenario.run("bounded",
            configuration: try .init(target: 3, exploredThrough: 2), checking: [.Target], deadlock: nil, behavior: .initialAndNext)
        let report = try scenario.checkReport(maximumStates: 1)
        guard case .incomplete = report.outcome else {
            Issue.record("\(report)")
            return
        }
        #expect(report.context.behavior == .initialAndNext)
        #expect(report.context.suppliedFairness?.isEmpty == true)
        #expect(report.context.traversalFairness.isEmpty)
        #expect(report.context.scenario?.displayName == "bounded")
        #expect(report.startingSnapshots.map(\.state.count) == [0])
        #expect(report.maximumStates == 1)
    }

    @Test("An interrupted direct check retains the machine's actual default fairness")
    func incompleteDefaultFairness() throws {
        let initial = try #require(try WaitingLockModel.Machine.initialMachines().first)
        let report = try initial.checkReport(properties: [.eventuallyOwns], checkDeadlock: false, maximumStates: 1)
        guard case .incomplete = report.outcome else {
            Issue.record("\(report)")
            return
        }
        #expect(report.context.suppliedFairness == nil)
        #expect(report.context.fairnessResolution == .resolved)
        #expect(report.context.traversalFairness.map(\.name) == (try initial.fairnessConditions().map(\.name)))
        #expect(report.context.traversalFairness.map(\.isStrong) == [false])
    }

    @Test("A named VIEW retains its authored name before traversal passes initial admission")
    func namedViewDuringInitialAdmission() throws {
        let scenario = TupleViewAdmissionModel.Machine.ValidationScenario.run("namedView", checking: [],
            deadlock: nil, view: .evaluated)
        let report = try scenario.checkReport(maximumStates: 1)
        #expect(report.selectedViewName == "evaluated")
        #expect(report.searchIdentity == .view)
        #expect(report.context.traversal?.initialIdentities == 1)
        #expect(report.context.traversal?.distinctStates == 1)
        guard case .incomplete = report.outcome else {
            Issue.record("Expected initial admission to reach the state limit")
            return
        }
    }

    @Test("A reached boundary match counts the evaluated state-constraint rejection")
    func reportsStateConstraintRejections() throws {
        let scenario = ReachabilityCounter.Machine.ValidationScenario.run("boundary",
            configuration: try .init(target: 2, exploredThrough: 1), checking: [.Target], deadlock: nil)
        let report = try scenario.checkReport(maximumStates: 2)
        #expect(report.context.hasStateConstraint == true)
        #expect(report.context.traversal?.exclusions.successorStateCandidates == 1)
        #expect(report.context.traversal?.distinctStates == 2)
        #expect(report.context.traversal?.retainedTransitions == 1)
        guard case .exhausted = report.outcome, case .reached(_, true?)? = report.goals[.Target] else {
            Issue.record("Expected a checked match at an excluded boundary")
            return
        }
    }

    @Test("An interrupted report discloses unavailable fairness and the traversal's actual identity")
    func unavailableFairnessPreservesSafety() throws {
        let scenario = NativeReportScopeScenario()
        let report = try scenario.checkReport(maximumStates: 2)
        #expect(report.context.fairnessResolution == .unavailable)
        #expect(report.context.suppliedFairness == nil)
        #expect(report.context.traversalFairness.isEmpty)
        #expect(report.searchIdentity == .fullSnapshot)
        #expect(report.selectedViewOperator == nil)
        guard case .counterexample(let violation) = report.outcome else {
            Issue.record("Expected the safety finding even though fairness resolution threw")
            return
        }
        #expect(violation.violations == [.invariant(.BelowTwo)])

        let limited = try scenario.checkReport(maximumStates: 1)
        guard case .incomplete = limited.outcome else {
            Issue.record("Expected the state limit before the safety violation")
            return
        }
        #expect(limited.searchIdentity == .fullSnapshot)
        #expect(limited.context.fairnessResolution == .unavailable)
        #expect(limited.context.traversal?.distinctStates == 1)
    }

    @Test("A simulation selection reports actual sampled starts even when invoking graph traversal")
    func selectedInitialSampling() throws {
        typealias Machine = FiniteRandomSubsetInitialModel.Machine
        let sample = Machine.ValidationScenario.run("sample", checking: [], deadlock: nil,
            checkingMode: .simulation(traces: 1, maximumDepth: 1))
        let full = Machine.ValidationScenario.run("full", checking: [], deadlock: nil)
        let sampledReport = try sample.checkReport(maximumStates: 8)
        let fullReport = try full.checkReport(maximumStates: 8)
        #expect(sampledReport.context.startingSelection == .sampledCandidates)
        #expect(Set(sampledReport.startingSnapshots.map(\.state.chosen)).count == 2)
        #expect(fullReport.context.startingSelection == .configuredCandidates)
        #expect(Set(fullReport.startingSnapshots.map(\.state.chosen)) == [1, 2, 3])
        // Both graphs exhaust. Only the one from every legal start can support exact completion.
        let exactSample = try sample.checkReport(maximumStates: 8, stateComparison: .exact).coverage
        #expect(exactSample.stopReason == .exhausted)
        #expect(!exactSample.context.enumeratesAllInitialStates)
        #expect(exactSample.exactExplorationUnmetReasons(requiring: []) == [.startsNotExhaustive(.sampledCandidates)])
        #expect(try full.checkReport(maximumStates: 8, stateComparison: .exact).coverage
            .exactExplorationUnmetReasons(requiring: []).isEmpty)
        var generator = SystemRandomNumberGenerator()
        let simulation = try sample.simulationReport(using: &generator)
        #expect(simulation.startingSelection == .sampledCandidates)
        #expect(Set(simulation.startingSnapshots.map(\.state.chosen)).count == 2)
        #expect(simulation.completedTraces == 1)
    }

    @Test("An unreachable observation and an unmet reachability requirement have distinct summaries")
    func goalIntent() throws {
        typealias Machine = ReachabilityCounter.Machine
        let configuration = try ReachabilityCounter.Configuration(target: 3, exploredThrough: 2)
        let standard = try Machine.makeMachine(configuration: configuration)
            .checkReport(properties: [.Target], checkDeadlock: false, maximumStates: 10)
        let required = Machine.ValidationScenario.run("required", configuration: configuration,
            checking: [.Target], deadlock: nil)
        let expectedAbsent = Machine.ValidationScenario.run("expectedAbsent", configuration: configuration,
            checking: [], expectingViolations: [.Target], deadlock: nil)
        let failed = try required.checkReport(maximumStates: 10)
        let met = try expectedAbsent.checkReport(maximumStates: 10)
        for report in [standard, failed, met] {
            guard case .exhausted = report.outcome, case .unreachable? = report.goals[.Target] else {
                Issue.record("\(report)")
                return
            }
        }
        #expect(standard.description.contains("Selected requirements · NONE"))
        #expect(failed.description.contains("Selected requirements · FAILED"))
        #expect(met.description.contains("Selected requirements · MET WITHIN SCOPE"))
        #expect(standard.selectionSummary == .noRequirements)
        #expect(failed.selectionSummary == .failed)
        #expect(met.selectionSummary == .metWithinScope)
        let observation = try #require(standard.propertyResults[.Target])
        #expect(observation.expected == nil)
        #expect(observation.observed == .violated)
        #expect(failed.propertyResults[.Target]?.expected == .satisfied)
        #expect(met.propertyResults[.Target]?.expected == .violated)
        #expect(failed.description.contains("Target  UNREACHABLE · expected reachable"))
        #expect(met.description.contains("Target  UNREACHABLE · expected unreachable"))

        let limited = try required.checkReport(maximumStates: 1)
        guard case .incomplete = limited.outcome, case .undetermined? = limited.goals[.Target] else {
            Issue.record("\(limited)")
            return
        }
        #expect(limited.description.contains("Selected requirements · UNDETERMINED"))
        #expect(limited.selectionSummary == .undetermined)
    }

    @Test("An observed goal survives a state limit or a later safety counterexample", arguments: [1, 2])
    func reachedGoalSurvivesEarlyStop(maximumStates: Int) throws {
        typealias Machine = SearchAgreementLimitBeforeViolation.Machine
        let scenario = Machine.ValidationScenario.run("firstSuccessorShouldBeUnreachable",
            checking: [.Never], expectingViolations: [.FirstSuccessor, .BelowTwo], deadlock: nil)
        let report = try scenario.checkReport(maximumStates: maximumStates)
        switch (maximumStates, report.outcome) {
        case (1, .incomplete): break
        case (2, .counterexample(let witness)):
            #expect(witness.trace.map(\.state.state.value) == [0, 2])
            #expect(report.propertyResults[.BelowTwo]?.observed == .violated)
        default: Issue.record("Expected a state limit at one state and a later safety violation at two states")
        }

        guard case .reached(let path, nil)? = report.goals[.FirstSuccessor] else {
            Issue.record("Expected the first reached successor, without claiming constraint exclusion")
            return
        }
        #expect(path.map(\.action) == [nil, .stepToOne])
        #expect(path.map(\.state.state.value) == [0, 1])
        var machine = try Machine.makeMachine()
        try machine.send(.stepToOne)
        #expect(machine.snapshot == path.last?.state)

        #expect(report.coverage.goals[.FirstSuccessor] == .reached(atConstraintBoundary: nil))
        #expect(report.propertyResults[.FirstSuccessor]?.observed == .satisfied)
        #expect(report.propertyResults[.FirstSuccessor]?.expected == .violated)
        guard case .undetermined? = report.goals[.Never] else {
            Issue.record("An unseen goal has no verdict after an early stop")
            return
        }
        #expect(report.propertyResults[.Never]?.observed == nil)
        #expect(report.selectionSummary == .failed)
    }

    @Test("An interrupted goal trace follows actual discoveries to the first matched arrival")
    func interruptedGoalDiscoveryPath() throws {
        typealias Machine = ReachabilityCounter.Machine
        let configuration = try ReachabilityCounter.Configuration(target: 2, exploredThrough: 2)
        var machine = try Machine.makeMachine(configuration: configuration)
        let report = try machine.checkReport(properties: [.Target], checkDeadlock: false, maximumStates: 2)
        guard case .incomplete = report.outcome, case .reached(let path, nil)? = report.goals[.Target] else {
            Issue.record("Expected an observed match before the final candidate could be admitted")
            return
        }
        #expect(report.coverage.goals[.Target] == .reached(atConstraintBoundary: nil))
        #expect(report.description.contains("constraint boundary unclassified"))
        #expect(path.map(\.state.state.count) == [0, 1, 2])
        #expect(path.first?.state == machine.snapshot)
        for step in path.dropFirst() {
            try machine.send(#require(step.action))
            #expect(machine.snapshot == step.state)
        }
    }

    @Test("Temporal findings are compared with the selected expectation")
    func temporalExpectation() throws {
        let scenario = try #require(ConditionalTemporalClaims.scenarios().first)
        let expectedViolation = try scenario.checkReport(maximumStates: 20)
        let initial = try #require(try scenario.initialMachines().first { $0.state.value == 0 })
        let unexpectedViolation = try initial.checkReport(properties: [.missesOtherInitial], checkDeadlock: false, maximumStates: 20)
        for report in [expectedViolation, unexpectedViolation] {
            guard case .exhausted(let graph) = report.outcome else {
                Issue.record("\(report)")
                return
            }
            #expect(graph.temporalResults[.missesOtherInitial]?.status == .violated)
        }
        #expect(expectedViolation.description.contains("Selected requirements · MET WITHIN SCOPE"))
        #expect(unexpectedViolation.description.contains("Selected requirements · FAILED"))
        #expect(expectedViolation.selectionSummary == .metWithinScope)
        #expect(unexpectedViolation.selectionSummary == .failed)
        #expect(expectedViolation.propertyResults[.missesOtherInitial]?.observed == .violated)
        #expect(expectedViolation.propertyResults[.missesOtherInitial]?.expected == .violated)
        #expect(expectedViolation.description.contains("· expected violation"))
    }

    @Test("A refinement failure can coexist with an exhausted search")
    func refinementRequirement() throws {
        typealias Machine = RefinementScenarioCounter.Machine
        let report = try Machine.makeMachine(configuration: .init(stride: 2))
            .checkReport(properties: [.UnitSteps], checkDeadlock: false, maximumStates: 10)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("\(report)")
            return
        }
        #expect(graph.refinementFailures[.UnitSteps] != nil)
        #expect(report.propertyResults[.UnitSteps]?.observed == .violated)
        #expect(report.selectionSummary == .failed)
        #expect(report.description.contains("Selected requirements · FAILED"))
    }

    @Test("A selected expected deadlock is met by a decisive deadlock")
    func deadlockExpectation() throws {
        typealias Machine = RefinementScenarioCounter.Machine
        let scenario = Machine.ValidationScenario.run("expectedDeadlock", configuration: try .init(stride: 1),
            checking: [], deadlock: .violated)
        let expected = try scenario.checkReport(maximumStates: 10)
        let initial = try #require(try scenario.initialMachines().first)
        let unexpected = try initial.checkReport(properties: [], checkDeadlock: true, maximumStates: 10)
        for report in [expected, unexpected] {
            guard case .counterexample(let witness) = report.outcome else {
                Issue.record("\(report)")
                return
            }
            #expect(witness.violations == [.deadlock])
            #expect(report.coverage.counterexampleAdmission == .admitted)
        }
        #expect(expected.description.contains("Selected requirements · MET WITHIN SCOPE"))
        #expect(unexpected.description.contains("Selected requirements · FAILED"))
        #expect(expected.description.contains("DEADLOCK · expected deadlock"))
        #expect(expected.selectionSummary == .metWithinScope)
        #expect(unexpected.selectionSummary == .failed)
        #expect(expected.deadlockResult?.observed == .violated)
        #expect(expected.deadlockResult?.expected == .violated)
        #expect(unexpected.deadlockResult?.expected == .satisfied)
    }

    @Test("A selected postcondition uses the summary of the actual exhausted search")
    func postconditionOutcome() throws {
        let scenarios = CheckingPostconditionModel.scenarios()
        let complete = try #require(scenarios.first { $0.postconditionName == "ExpectedDiameter" })
        let rejected = try #require(scenarios.first { $0.postconditionName == "RejectedDiameter" })
        for (scenario, verdict) in [(complete, ValidationExpectation.satisfied), (rejected, .violated)] {
            let report = try scenario.checkReport(maximumStates: 10)
            guard case .exhausted = report.outcome else {
                Issue.record("\(report)")
                return
            }
            #expect(report.postconditionResult?.name == scenario.postconditionName)
            #expect(report.postconditionResult?.result.observed == verdict)
            #expect(report.postconditionResult?.result.expected == verdict)
            #expect(report.selectionSummary == .metWithinScope)
        }

        typealias Scenario = CheckingPostconditionModel.Machine.ValidationScenario
        let mislabelled = Scenario.run("Wrong expectation", checking: [], deadlock: nil,
            postcondition: .expectedDiameter, expectingPostcondition: .violated)
        let mismatched = try mislabelled.checkReport(maximumStates: 10)
        #expect(mismatched.postconditionResult?.result.observed == .satisfied)
        #expect(mismatched.selectionSummary == .failed)

        let report = try complete.checkReport(maximumStates: 1)
        let result = try #require(report.postconditionResult)
        #expect(result.name == "ExpectedDiameter")
        #expect(result.result.expected == .satisfied)
        #expect(result.result.observed == nil)
        #expect(report.selectionSummary == .undetermined)
    }
}
