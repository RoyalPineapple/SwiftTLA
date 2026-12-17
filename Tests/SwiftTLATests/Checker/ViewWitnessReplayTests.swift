import Foundation
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct ViewWitnessReplayTests {
    private typealias Run = ViewLassoCounter.Machine.ValidationScenario

    @Test("a quotient cycle cannot claim that a terminal concrete arrival repeats the start")
    func redirectedEdgeDoesNotProduceAFairLasso() throws {
        let run = Run.run("phaseOnly", checking: [.reachesEnd], deadlock: nil, view: .phaseOnly)
        let report = try run.checkReport(maximumStates: 4)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Expected the two-representative search to exhaust")
            return
        }

        var concrete = try ViewLassoCounter.Machine.makeMachine()
        let first = concrete.snapshot
        try concrete.send(.advance)
        let middle = concrete.snapshot
        let projectedClosingEdge = try #require(graph.transitions[middle]?.first)
        #expect(projectedClosingEdge.action == .advance)
        #expect(projectedClosingEdge.target == first)
        #expect(try concrete.successor(for: projectedClosingEdge.action, matching: first) == nil)
        try concrete.send(projectedClosingEdge.action)
        #expect(concrete.state.phase == first.state.phase)
        #expect(concrete.state.history == 2)
        #expect(concrete.snapshot != projectedClosingEdge.target)
        #expect(try !concrete.isEnabled(.advance))
        #expect(try concrete.successors().isEmpty)

        let temporal = try #require(graph.temporalResults[.reachesEnd])
        #expect(temporal.status == .unavailable)
        #expect(temporal.reason == .viewOmittedSnapshots)
        #expect(temporal.witness == nil)
        let start = try ViewLassoCounter.Machine.makeMachine()
        #expect(try graph.replayFairCycle(for: .reachesEnd, from: start) == nil)
        typealias Machine = ViewLassoCounter.Machine
        let projectedCycle = FairLassoWitness<Machine.Snapshot, Machine.Action?>(
            prefix: [first], cycle: [first, middle, projectedClosingEdge.target], prefixActions: [],
            cycleActions: [.advance, projectedClosingEdge.action])
        #expect(projectedCycle.cycle.first == projectedCycle.cycle.last)
        do {
            _ = try graph.replayConcreteLasso(projectedCycle, from: start)
            Issue.record("Public replay accepted a redirected closing edge")
        } catch CounterexampleReplayError.snapshotMismatch(step: 2) {}
        #expect(report.searchIdentity == .view)
        #expect(report.propertyResults[.reachesEnd]?.observed == nil)
        #expect(report.propertyResults[.reachesEnd]?.expected == .satisfied)
        #expect(report.selectionSummary == .undetermined)
        #expect(!report.description.contains("Checked fair cycle"))
    }

    @Test("configured TLC distinguishes terminal progress from a concrete repeating cycle",
          .enabled(if: pinnedTLCIsInstalled))
    func configuredConcreteCycles() throws {
        let fixture = "ViewWitnessReplayFixtures.swift"
        let terminal = try compiledFixture(ViewLassoCounter.self, in: fixture)
        let terminalRun = Run.run("terminal", checking: [.reachesEnd], deadlock: nil)
        let terminalResult = try pinnedTLCRun(bundle: terminal.render(validation: terminalRun).tlaBundle, id: "view-lasso-terminal")
        try #require(terminalResult.outcome == .completed, "\(terminalResult.output)")
        print("Semantic probe · view-lasso-terminal · TLC=\(terminalResult.outcome)")

        let cycling = try compiledFixture(RepeatableViewedCycle.self, in: fixture)
        let cyclingRun = RepeatableViewedCycle.Machine.ValidationScenario.run("cycle", checking: [.reachesEnd], deadlock: nil)
        let cycleResult = try pinnedTLCRun(bundle: cycling.render(validation: cyclingRun).tlaBundle, id: "view-lasso-cycle")
        try #require(cycleResult.outcome == .livenessViolation, "\(cycleResult.output)")
        print("Semantic probe · view-lasso-cycle · TLC=\(cycleResult.outcome)")
    }

    @Test("complete and injective VIEW searches still establish progress")
    func concreteProgressIsPreserved() throws {
        let views: [Run.View?] = [nil, .includingHistory]
        for view in views {
            let run = Run.run("reachEnd", checking: [.reachesEnd], deadlock: nil, view: view)
            let graph = try run.explore(maximumStates: 4)
            #expect(graph.initialStates.count == 1)
            #expect(graph.transitions.count == 3)
            #expect(graph.temporalResults[.reachesEnd]?.status == .satisfied)
        }
    }

    @Test("a missing projected goal and a reached goal retain different scopes and observations")
    func projectedGoalRemainsScoped() throws {
        let views: [Run.View?] = [nil, .includingHistory, .phaseOnly]
        for view in views {
            let run = Run.run("goalScope", checking: [.atMiddle, .reachesEnd],
                expectingViolations: [.atEnd], deadlock: nil, view: view)
            let report = try run.checkReport(maximumStates: 3)
            let coverage = report.coverage
            let omitted = view == .phaseOnly
            #expect(coverage.stopReason == .exhausted)
            #expect(coverage.searchIdentity == (view == nil ? .fullSnapshot : .view))
            #expect(coverage.context.startingSelection == .configuredCandidates)
            #expect(coverage.startingCandidates == 1)
            #expect(coverage.context.traversal?.distinctStates == (omitted ? 2 : 3))
            #expect(coverage.context.traversal?.viewOmittedSnapshots == (view == nil ? nil : omitted))
            #expect(coverage.propertyResults[.atEnd]?.expected == .violated)
            #expect(coverage.propertyResults[.atMiddle]?.observed == .satisfied)
            #expect(coverage.goals[.atMiddle] == .reached(atConstraintBoundary: false))
            guard case .reached(let path, _)? = report.goals[.atMiddle] else {
                Issue.record("Expected an actual witness for the retained middle state")
                continue
            }
            var replay = try ViewLassoCounter.Machine.makeMachine()
            #expect(path.first?.state == replay.snapshot)
            try replay.send(#require(path.last?.action))
            #expect(path.last?.state == replay.snapshot)
            #expect(replay.state.history == 1)

            if omitted {
                guard case .exhausted(let graph) = report.outcome, case .notReachedWithinView? = report.goals[.atEnd] else {
                    Issue.record("Expected absence only within the explored VIEW")
                    continue
                }
                #expect(graph.reachabilityResults[.atEnd] == .notReachedWithinView)
                #expect(coverage.goals[.atEnd] == .notReachedWithinView)
                #expect(coverage.propertyResults[.atEnd]?.observed == .violated)
                #expect(coverage.propertyResults[.reachesEnd]?.observed == nil)
                #expect(coverage.selectionSummary == .undetermined)
                #expect(report.description.contains("atEnd  NOT REACHED WITHIN VIEW"))
                #expect(coverage.oneLineSummary.hasPrefix("Goal reached, Goal not reached within VIEW"))
            } else {
                #expect(coverage.goals[.atEnd] == .reached(atConstraintBoundary: false))
                #expect(coverage.propertyResults[.atEnd]?.observed == .satisfied)
                #expect(coverage.propertyResults[.reachesEnd]?.observed == .satisfied)
                #expect(coverage.selectionSummary == .failed)
            }
        }

        let scoped = Run.run("expectedWithinView", checking: [], expectingViolations: [.atEnd],
            deadlock: nil, view: .phaseOnly)
        let report = try scoped.checkReport(maximumStates: 3)
        #expect(report.coverage.selectionSummary == .metWithinScope)
        #expect(report.coverage.goals[.atEnd] == .notReachedWithinView)
    }

    @Test("the same safety violation stays undetermined at one state regardless of its expectation")
    func expectedViolationAfterLimit() throws {
        for expectsViolation in [false, true] {
            let checking: Set<Run.Property> = expectsViolation ? [] : [.beforeEnd]
            let expecting: Set<Run.Property> = expectsViolation ? [.beforeEnd] : []
            let run = Run.run("violationAfterLimit", checking: checking, expectingViolations: expecting, deadlock: nil)
            let expected: ValidationExpectation = expectsViolation ? .violated : .satisfied
            let limited = try run.checkReport(maximumStates: 1)
            #expect(limited.coverage.stopReason == .stateLimit)
            #expect(limited.coverage.maximumStates == 1)
            #expect(limited.coverage.context.traversal?.distinctStates == 1)
            #expect(limited.propertyResults[.beforeEnd]?.observed == nil)
            #expect(limited.propertyResults[.beforeEnd]?.expected == expected)
            #expect(limited.selectionSummary == .undetermined)
            #expect(limited.description.contains("beforeEnd  UNDETERMINED · state limit"))
            #expect(limited.coverage.oneLineSummary.hasPrefix("Selected checks undetermined"))
            #expect(limited.coverage.oneLineSummary.contains("full snapshot identity"))
            #expect(limited.coverage.oneLineSummary.contains("1 starting candidate (all legal starts)"))
            #expect(limited.coverage.oneLineSummary.contains("stopped at 1-state limit"))
            #expect(!limited.coverage.oneLineSummary.contains("\n"))

            let complete = try run.checkReport(maximumStates: 3)
            #expect(complete.coverage.stopReason == .counterexample)
            #expect(complete.coverage.maximumStates == 3)
            #expect(complete.propertyResults[.beforeEnd]?.observed == .violated)
            #expect(complete.propertyResults[.beforeEnd]?.expected == expected)
            #expect(complete.selectionSummary == (expectsViolation ? .metWithinScope : .failed))
            let expectationText = expectsViolation ? "expected violation" : "expected to hold"
            #expect(complete.description.contains("beforeEnd  VIOLATED · \(expectationText)"))
            #expect(complete.coverage.oneLineSummary.hasPrefix("Property violated"))
            #expect(complete.coverage.oneLineSummary.contains("stopped on counterexample within 3-state limit"))
            let matchText = expectsViolation ? "MET WITHIN SCOPE" : "FAILED"
            #expect(complete.coverage.oneLineSummary.hasSuffix("selected requirements \(matchText)"))
            guard case .counterexample(let witness) = complete.outcome else {
                Issue.record("Expected the concrete terminal violation")
                continue
            }
            #expect(witness.trace.map(\.state.state.history) == [0, 1, 2])
        }

        let projected = Run.run("projectedSafety", checking: [.beforeEnd], deadlock: nil, view: .phaseOnly)
        let reduced = try projected.checkReport(maximumStates: 3).coverage
        #expect(reduced.stopReason == .exhausted)
        #expect(reduced.context.traversal?.viewOmittedSnapshots == true)
        #expect(reduced.propertyResults[.beforeEnd]?.observed == .satisfied)
        #expect(reduced.selectionSummary == .metWithinScope)
        #expect(reduced.oneLineSummary.hasPrefix("Selected checks held"))
        #expect(reduced.oneLineSummary.contains("VIEW phaseOnly"))
        #expect(reduced.oneLineSummary.contains("VIEW omitted snapshots"))
        #expect(reduced.oneLineSummary.contains("3 properties omitted"))
        #expect(reduced.oneLineSummary.contains("search exhausted within 3-state limit"))
    }

    @Test("parity reports concrete reachability and leave an omitted goal inconclusive")
    func parityRetainsTheGoalScope() throws {
        let model = try compiledFixture(ViewLassoCounter.self, in: "ViewWitnessReplayFixtures.swift")
        let views: [Run.View?] = [nil, .includingHistory, .phaseOnly]
        for view in views {
            let run = Run.run("goalParity", checking: [.atEnd, .atMiddle], deadlock: nil, view: view)
            let rendered = try model.render(validation: run)
            let checked = try NativeValidationRunner.check(scenario: run, rendered: rendered, maximumStates: 3)
            let evidence = try NativeScenarioRun(run, rendered: rendered, maximumStates: 3)
            if view == .phaseOnly {
                #expect(checked.report.properties["atEnd"] == .unavailable)
                #expect(evidence.native.checks.properties["atEnd"] == .unavailable)

                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: directory) }
                _ = try NativeValidationRunner.run(scenario: run, caseID: "view-goal-scope",
                    rendered: rendered, maximumStates: 3, to: directory)
                let bytes = try Data(contentsOf: directory.appendingPathComponent("report.json"))
                let exported = try JSONDecoder().decode(NativeValidationReport.self, from: bytes)
                #expect(exported.graphComplete)
                #expect(exported.properties == ["atEnd": .unavailable, "atMiddle": .reached])
            } else {
                #expect(checked.report.properties["atEnd"] == .reached)
                guard case .reached? = evidence.native.checks.properties["atEnd"] else {
                    Issue.record("Expected a concrete reachability result")
                    continue
                }
            }
            #expect(checked.report.properties["atMiddle"] == .reached)
        }
    }

    @Test("an exact stuttering counterexample remains available with a merged VIEW")
    func concreteCounterexampleIsPreserved() throws {
        let run = Run.run("mayStutter", checking: [.reachesEnd], deadlock: nil,
            behavior: .initialAndNext, view: .phaseOnly)
        let start = try ViewLassoCounter.Machine.makeMachine()
        let initial = start.snapshot
        let graph = try run.explore(maximumStates: 4)
        let temporal = try #require(graph.temporalResults[.reachesEnd])
        let witness = try #require(temporal.witness)
        #expect(temporal.status == .violated)
        #expect(witness.prefix == [initial])
        #expect(witness.cycle == [initial, initial])
        #expect(witness.cycleActions == [nil])
        let replay = try #require(try graph.replayFairCycle(for: .reachesEnd, from: start))
        #expect(replay.machine.snapshot == initial)
        #expect(replay.witness == witness)
        #expect(replay.fairness.isEmpty)
    }

    @Test("a fair concrete cycle remains replayable alongside a VIEW redirect", arguments: [false, true])
    func fairCycleReplaysAcrossClosingEdge(usesView: Bool) throws {
        typealias Machine = RepeatableViewedCycle.Machine
        let run = Machine.ValidationScenario.run("repeat", checking: [.reachesEnd], deadlock: nil,
            view: usesView ? .phaseOnly : nil)
        let report = try run.checkReport(maximumStates: 4)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("Expected an exhausted graph with a temporal result")
            return
        }

        let initial = try Machine.makeMachine()
        var terminal = initial
        try terminal.send(.advance)
        let middle = terminal.snapshot
        try terminal.send(.abandon)
        #expect(terminal.state.phase == initial.state.phase)
        #expect(terminal.state.history == 2)
        #expect(try terminal.successors().isEmpty)
        let redirected = try #require(graph.transitions[middle]?.first { $0.action == .abandon })
        #expect(redirected.target == (usesView ? initial.snapshot : terminal.snapshot))
        #expect(report.searchIdentity == (usesView ? .view : .fullSnapshot))
        #expect(graph.transitions.count == (usesView ? 2 : 3))

        let result = try #require(graph.temporalResults[.reachesEnd])
        #expect(result.status == .violated)
        #expect(result.reason == .violatingFairLasso)
        #expect(report.propertyResults[.reachesEnd]?.observed == .violated)
        #expect(report.selectionSummary == .failed)
        #expect(report.effectiveFairness?.map(\.isStrong) == [false])
        #expect(report.description.contains("Checked fair cycle"))
        let steps = report.description.split(separator: "\n").filter { $0.contains("[snapshot ") }
        try #require(steps.count == 4)
        #expect(steps[0].hasSuffix("[snapshot 0]"))
        #expect(steps[1].hasSuffix("[snapshot 0]"))
        #expect(steps[2].hasSuffix("[snapshot 1]"))
        #expect(steps[3].hasSuffix("[snapshot 0]"))

        let witness = try #require(result.witness)
        #expect(witness.prefix == [initial.snapshot])
        #expect(witness.prefixActions.isEmpty)
        #expect(witness.cycle == [initial.snapshot, middle, initial.snapshot])
        #expect(witness.cycleActions == [.advance, .advance])

        let replayEvidence = try #require(try graph.replayFairCycle(for: .reachesEnd, from: initial))
        #expect(replayEvidence.machine.snapshot == initial.snapshot)
        #expect(replayEvidence.witness == witness)
        #expect(replayEvidence.fairness.map(\.isStrong) == [false])
        do {
            _ = try graph.replayFairCycle(for: .reachesEnd, from: terminal)
            Issue.record("A terminal concrete arrival cannot substitute for the lasso start")
        } catch CounterexampleReplayError.snapshotMismatch(step: 0) {}

        var replay = initial
        for _ in 0..<2 {
            for (action, target) in zip(witness.cycleActions, witness.cycle.dropFirst()) {
                let action = try #require(action)
                let before = replay.snapshot
                #expect(try replay.isEnabled(action))
                try replay.send(action)
                #expect(replay.snapshot == target)
                #expect(replay.state.history != before.state.history)
            }
            #expect(replay.snapshot == initial.snapshot)
        }
    }

    @Test("a fair cycle that closes concretely is not claimed, or ruled out, when VIEW breaks it")
    func concreteCycleCanDisappearFromAView() throws {
        typealias Machine = CycleHiddenByView.Machine
        let start = try Machine.makeMachine()
        var walker = start
        try walker.send(.enter)
        let loop = walker.snapshot
        try walker.send(.turn)
        let turned = walker.snapshot
        #expect(turned != loop)
        try walker.send(.turn)
        #expect(walker.snapshot == loop)

        let full = try Machine.ValidationScenario.run("full", checking: [], expectingViolations: [.finishes], deadlock: nil)
            .checkReport(maximumStates: 4, stateComparison: .exact)
        guard case .exhausted(let graph) = full.outcome else {
            Issue.record("Expected four complete states")
            return
        }
        let replay = try #require(try graph.replayFairCycle(for: .finishes, from: start))
        #expect(Set(replay.witness.cycle) == [loop, turned])
        #expect(full.propertyResults[.finishes]?.observed == .violated)
        #expect(full.selectionSummary == .metWithinScope)
        guard case .complete(let completion) = full.coverage.exactExplorationEvidence(requiring: [.finishes]) else {
            Issue.record("An exhausted exact search with an expected violation is still complete")
            return
        }
        #expect(completion.coverage.propertyResults[.finishes]?.observed == .violated)
        #expect(completion.coverage.propertyResults[.finishes]?.expected == .violated)

        let reduced = try Machine.ValidationScenario.run("reduced", checking: [.finishes], deadlock: nil, view: .phaseOnly)
            .checkReport(maximumStates: 4, stateComparison: .exact)
        guard case .exhausted(let projected) = reduced.outcome else {
            Issue.record("Expected three representatives")
            return
        }
        let redirected = try #require(projected.transitions[loop]?.first)
        #expect(redirected.target != turned)
        #expect(projected.transitions[redirected.target]?.isEmpty == true)
        #expect(projected.transitions.count == 3)
        #expect(projected.temporalResults[.finishes]?.status == .unavailable)
        #expect(projected.temporalResults[.finishes]?.reason == .viewOmittedSnapshots)
        #expect(try projected.replayFairCycle(for: .finishes, from: start) == nil)
        #expect(reduced.propertyResults[.finishes]?.observed == nil)
        #expect(reduced.selectionSummary == .undetermined)
        #expect(reduced.coverage.exactExplorationUnmetReasons(requiring: [.finishes])
            == [.projectedSearch, .propertiesUndetermined([.finishes])])
    }

    @Test("reversing two merged starts keeps concrete findings and discloses a missed goal")
    func initialSnapshotOmissionIsDetectedWithoutAnyRedirectedEdge() throws {
        typealias Machine = ViewLassoCounter.Machine
        let run = Run.run("starts", checking: [.reachesEnd, .atEnd], deadlock: nil,
            behavior: .initialAndNext, view: .phaseOnly)
        let start = try Machine.makeMachine()
        var terminal = start
        try terminal.send(.advance)
        try terminal.send(.advance)
        #expect(start.state.phase == terminal.state.phase)

        for initial in [[terminal, terminal], [terminal, start], [start, terminal]] {
            let result = try ReachabilityGraph<Machine>.check(initialMachines: initial, maximumStates: 4,
                checking: run.checking, behavior: run.behavior, fairness: nil) { checking, stop, goal, fairness, emit in
                    try run.runValidation(initialMachines: initial, maximumStates: 4, checking: checking,
                        stopOnViolation: stop, stopOnReachability: goal, fairness: fairness, emit: emit)
                }
            guard case .exhausted(let graph) = result else {
                Issue.record("Expected the VIEW graph to exhaust")
                continue
            }
            #expect(graph.initialStates == [initial[0].snapshot])
            let temporal = try #require(graph.temporalResults[.reachesEnd])
            if initial[0].snapshot == terminal.snapshot {
                #expect(graph.transitions[terminal.snapshot]?.isEmpty == true)
                #expect(graph.reachabilityResults[.atEnd] == .reached(terminal.snapshot))
                #expect(temporal.status == (initial[1].snapshot == terminal.snapshot ? .satisfied : .unavailable))
            } else {
                #expect(graph.reachabilityResults[.atEnd] == .notReachedWithinView)
                let witness = try #require(temporal.witness)
                #expect(temporal.status == .violated)
                #expect(witness.prefix == [start.snapshot])
                #expect(witness.cycle == [start.snapshot, start.snapshot])
                #expect(witness.cycleActions == [nil])
            }
        }
    }
}
