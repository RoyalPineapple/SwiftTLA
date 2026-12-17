import GeneratedMachineDocumentation
import SwiftTLA
import XCTest

final class NativeCoverageClientTests: XCTestCase {
    func testHiddenHistorySeparatesRepresentativeCoverageFromTheFullFinding() throws {
        typealias Machine = ViewedHistoryReport.Machine
        let scenario = Machine.ValidationScenario.run("phaseOnly", checking: [.historyBelowTwo],
            deadlock: nil, view: .phaseKey)
        let reduced = try scenario.checkReport(maximumStates: 3, stateComparison: .fingerprint64)
        let coverage = reduced.coverage
        XCTAssertEqual(coverage.stateComparison, .exact)
        XCTAssertEqual(coverage.exactExplorationUnmetReasons(requiring: [.historyBelowTwo]), [.projectedSearch])
        XCTAssertEqual(coverage.stopReason, .exhausted)
        XCTAssertEqual(coverage.searchIdentity, .view)
        XCTAssertEqual(coverage.selectedViewName, "phaseKey")
        XCTAssertEqual(coverage.context.startingSelection, .configuredCandidates)
        XCTAssertEqual(coverage.startingCandidates, 1)
        XCTAssertEqual(reduced.startingSnapshots.map(\.state.history), [0])
        XCTAssertEqual(coverage.maximumStates, 3)
        XCTAssertEqual(coverage.context.traversal?.initialIdentities, 1)
        XCTAssertEqual(coverage.context.traversal?.distinctStates, 2)
        XCTAssertEqual(coverage.context.traversal?.retainedTransitions, 2)
        XCTAssertEqual(coverage.propertyResults[.historyBelowTwo]?.observed, .satisfied)
        XCTAssertEqual(coverage.propertyResults[.historyBelowTwo]?.expected, .satisfied)
        XCTAssertEqual(coverage.omittedProperties, [.historyAtOne, .historyAtTwo, .historyAtZero])
        XCTAssertEqual(coverage.selectionSummary, .metWithinScope)
        XCTAssertTrue(reduced.description.contains("scoped to retained representatives"))
        let omittedLine = reduced.description.split(separator: "\n").first { $0.hasPrefix("Checks omitted · ") }
        XCTAssertEqual(omittedLine,
            "Checks omitted · historyAtOne, historyAtTwo, historyAtZero, deadlock, postcondition, public action expectations")

        for expectsViolation in [false, true] {
            let checked: Set<Machine.Property> = expectsViolation ? [] : [.historyBelowTwo]
            let expected: Set<Machine.Property> = expectsViolation ? [.historyBelowTwo] : []
            let full = try Machine.ValidationScenario.run("fullHistory", checking: checked,
                expectingViolations: expected, deadlock: nil).checkReport(maximumStates: 3, stateComparison: .exact)
            XCTAssertEqual(full.coverage.stateComparison, .exact)
            XCTAssertEqual(full.coverage.exactExplorationUnmetReasons(requiring: [.historyBelowTwo]),
                           [.searchStopped(.counterexample)])
            XCTAssertEqual(full.coverage.stopReason, .counterexample)
            XCTAssertEqual(full.coverage.searchIdentity, .fullSnapshot)
            XCTAssertNil(full.coverage.selectedViewName)
            XCTAssertEqual(full.coverage.startingCandidates, 1)
            XCTAssertEqual(full.coverage.maximumStates, 3)
            XCTAssertEqual(full.coverage.propertyResults[.historyBelowTwo]?.observed, .violated)
            XCTAssertEqual(full.coverage.propertyResults[.historyBelowTwo]?.expected,
                expectsViolation ? .violated : .satisfied)
            XCTAssertEqual(full.coverage.selectionSummary, expectsViolation ? .metWithinScope : .failed)
            guard case .counterexample(let witness) = full.outcome else {
                XCTFail("Expected the two advances to reach history 2")
                return
            }
            XCTAssertEqual(witness.trace.map(\.action), [nil, .advance, .advance])
            XCTAssertEqual(witness.trace.map(\.state.state.history), [0, 1, 2])
            let start = try Machine.makeMachine()
            let publicReplay = try witness.replay(from: start)
            let evidence = try XCTUnwrap(publicReplay.publicSendEvidence)
            XCTAssertEqual(evidence.stepCount, 2)
            XCTAssertEqual(evidence.machine.snapshot, witness.trace.last?.state)

            let callback = try witness.replay(from: start) { machine, action in try machine.send(action) }
            XCTAssertEqual(callback.machine.snapshot, evidence.machine.snapshot)
            XCTAssertEqual(callback.dispatch, .callerSupplied)
            XCTAssertNil(callback.publicSendEvidence)
        }
    }

    func testProjectedGoalAbsenceStaysScoped() throws {
        typealias Machine = ViewedHistoryReport.Machine
        let projected = try Machine.ValidationScenario.run("phaseGoals", checking: [.historyAtOne],
            expectingViolations: [.historyAtTwo], deadlock: nil, view: .phaseKey).checkReport(maximumStates: 3)
        let scoped = projected.coverage
        XCTAssertEqual(scoped.stopReason, .exhausted)
        XCTAssertEqual(scoped.searchIdentity, .view)
        XCTAssertEqual(scoped.context.traversal?.viewOmittedSnapshots, true)
        XCTAssertEqual(scoped.goals[.historyAtOne], .reached(atConstraintBoundary: false))
        XCTAssertEqual(scoped.goals[.historyAtTwo], .notReachedWithinView)
        XCTAssertEqual(scoped.propertyResults[.historyAtTwo]?.expected, .violated)
        XCTAssertEqual(scoped.selectionSummary, .metWithinScope)
        XCTAssertTrue(projected.description.contains("historyAtTwo  NOT REACHED WITHIN VIEW"))
        XCTAssertFalse(projected.description.contains("historyAtTwo  UNREACHABLE"))

        let concrete = Machine.ValidationScenario.run("fullGoals", checking: [.historyAtOne],
            expectingViolations: [.historyAtTwo], deadlock: nil)
        let full = try concrete.checkReport(maximumStates: 3, stateComparison: .exact)
        let complete = full.coverage
        let required: Set<Machine.Property> = [.historyAtOne, .historyAtTwo]
        guard case .complete(let evidence) = complete.exactExplorationEvidence(requiring: required) else {
            return XCTFail("Expected exact completion from all legal starts")
        }
        XCTAssertEqual(evidence.requiredProperties, required)
        XCTAssertEqual(evidence.coverage.propertyResults[.historyAtTwo]?.observed, .satisfied)
        XCTAssertEqual(evidence.coverage.propertyResults[.historyAtTwo]?.expected, .violated)
        XCTAssertEqual(evidence.coverage.selectionSummary, .failed)
        let hashed = try concrete.checkReport(maximumStates: 3, stateComparison: .fingerprint64)
        guard case .insufficient(let hashedReasons) = hashed.coverage.exactExplorationEvidence(requiring: required) else {
            return XCTFail("A fingerprint search supplied exact completion")
        }
        XCTAssertEqual(hashedReasons, [.fingerprintComparison])
        XCTAssertEqual(hashed.coverage.propertyResults[.historyAtTwo]?.observed, .satisfied)
        XCTAssertEqual(hashed.coverage.selectionSummary, .failed)
        XCTAssertEqual(complete.stopReason, .exhausted)
        XCTAssertEqual(complete.searchIdentity, .fullSnapshot)
        XCTAssertNil(complete.context.traversal?.viewOmittedSnapshots)
        XCTAssertEqual(complete.goals[.historyAtTwo], .reached(atConstraintBoundary: false))
        XCTAssertEqual(complete.propertyResults[.historyAtTwo]?.observed, .satisfied)
        XCTAssertEqual(complete.selectionSummary, .failed)
        guard case .reached(let path, _)? = full.goals[.historyAtTwo] else {
            return XCTFail("Expected a concrete path to history 2")
        }
        var replay = try Machine.makeMachine()
        XCTAssertEqual(path.first?.state, replay.snapshot)
        XCTAssertEqual(path.map(\.state.state.history), [0, 1, 2])
        for step in path.dropFirst() {
            try replay.send(XCTUnwrap(step.action))
            XCTAssertEqual(replay.snapshot, step.state)
        }

        let interrupted = try concrete.checkReport(maximumStates: 1)
        XCTAssertEqual(interrupted.coverage.stopReason, .stateLimit)
        XCTAssertEqual(interrupted.coverage.goals[.historyAtOne], .reached(atConstraintBoundary: nil))
        XCTAssertEqual(interrupted.coverage.goals[.historyAtTwo], .undetermined)
        XCTAssertTrue(interrupted.description.contains("constraint boundary unclassified"))

    }

    func testMidnightSeparatesAnInteractionFailureFromTheSearchStop() throws {
        let scenario = BrokenMidnightReport.midnight
        let exhausted = try scenario.checkReport(maximumStates: 3)
        XCTAssertEqual(exhausted.coverage.stopReason, .exhausted)
        XCTAssertEqual(exhausted.coverage.searchIdentity, .fullSnapshot)
        XCTAssertEqual(exhausted.coverage.context.startingSelection, .configuredCandidates)
        XCTAssertEqual(exhausted.startingSnapshots.map(\.state), [.init(hour: 23, minute: 59, second: 59)])
        XCTAssertEqual(exhausted.coverage.maximumStates, 3)
        XCTAssertEqual(exhausted.coverage.context.traversal?.distinctStates, 2)
        XCTAssertEqual(exhausted.coverage.context.traversal?.retainedTransitions, 1)
        XCTAssertEqual(exhausted.coverage.propertyResults[.validTime]?.observed, .satisfied)
        XCTAssertEqual(exhausted.coverage.propertyResults[.validTime]?.expected, .satisfied)
        XCTAssertEqual(exhausted.coverage.publicActions.map(\.name), ["midnightRollover"])
        XCTAssertEqual(exhausted.coverage.publicActions.map(\.verdict), [.failed])
        XCTAssertEqual(exhausted.coverage.selectionSummary, .failed)
        XCTAssertTrue(exhausted.description.contains("midnightRollover  failed"))
        guard case .exhausted(let graph) = exhausted.outcome else {
            XCTFail("Expected both clock states to be exhausted")
            return
        }
        let start = try XCTUnwrap(graph.initialStates.first)
        let rollover = try XCTUnwrap(graph.transitions[start]?.first)
        XCTAssertEqual(rollover.action, .tick)
        XCTAssertEqual(rollover.target.state, .init(hour: 23, minute: 0, second: 0))

        let limited = try scenario.checkReport(maximumStates: 1)
        XCTAssertEqual(limited.coverage.stopReason, .stateLimit)
        XCTAssertEqual(limited.coverage.startingCandidates, 1)
        XCTAssertEqual(limited.coverage.maximumStates, 1)
        XCTAssertEqual(limited.coverage.context.traversal?.distinctStates, 1)
        XCTAssertEqual(limited.coverage.context.traversal?.retainedTransitions, 0)
        XCTAssertNil(limited.coverage.propertyResults[.validTime]?.observed)
        XCTAssertEqual(limited.coverage.propertyResults[.validTime]?.expected, .satisfied)
        XCTAssertEqual(limited.coverage.publicActions.map(\.verdict), [.failed])
        XCTAssertEqual(limited.coverage.selectionSummary, .failed)
        XCTAssertTrue(limited.description.contains("INCOMPLETE"))
        XCTAssertFalse(limited.description.contains("COUNTEREXAMPLE"))
    }

    func testExcludedCandidatesCannotSupplyExactCompletion() throws {
        let report = try ConstraintReport.Machine.ValidationScenario.run("excluded", checking: [], deadlock: nil)
            .checkReport(maximumStates: 1, stateComparison: .exact)
        XCTAssertEqual(report.coverage.stopReason, .exhausted)
        XCTAssertTrue(report.coverage.context.enumeratesAllInitialStates)
        guard case .insufficient(let reasons) = report.coverage.exactExplorationEvidence(requiring: []),
              case .excludedCandidates(let excluded)? = reasons.first else {
            return XCTFail("A constrained search supplied completion for the unconstrained state space")
        }
        XCTAssertEqual(reasons.count, 1)
        XCTAssertEqual(excluded.initialStateCandidates, 1)
        XCTAssertEqual(excluded.successorStateCandidates, 1)
        XCTAssertEqual(excluded.actionCandidates, 1)
        XCTAssertEqual(excluded.frozenCandidates, 0)
    }

    func testClockDefaultDescriptionBoundsTheStartPreview() throws {
        let clock = try ClockModel.Machine.makeMachine(.init(hour: 16, minute: 19, second: 59))
        let current = try clock.checkReport(properties: [.validTime], checkDeadlock: false, maximumStates: 1, stateComparison: .exact)
        XCTAssertEqual(current.coverage.context.startingSelection, .currentSnapshot)
        XCTAssertEqual(current.coverage.startingCandidates, 1)
        XCTAssertEqual(current.startingSnapshots, [clock.snapshot])
        XCTAssertEqual(try current.startingSnapshotDescriptions(), [clock.describeForReport(clock.snapshot)])
        guard case .insufficient(let currentReasons) = current.coverage.exactExplorationEvidence(requiring: [.validTime]) else {
            return XCTFail("A current-snapshot search supplied all-starts completion for the clock")
        }
        XCTAssertTrue(currentReasons.contains(.startsNotExhaustive(.currentSnapshot)))

        let report = try ClockChecks.clockSafety.checkReport(maximumStates: 1)
        XCTAssertEqual(report.coverage.stopReason, .stateLimit)
        XCTAssertEqual(report.coverage.context.startingSelection, .configuredCandidates)
        XCTAssertEqual(report.coverage.startingCandidates, 86_400)
        XCTAssertEqual(report.coverage.context.traversal?.initialIdentities, 1)
        XCTAssertEqual(report.startingSnapshots.count, 86_400)
        let seconds = Set(report.startingSnapshots.map {
            ($0.state.hour * 60 + $0.state.minute) * 60 + $0.state.second
        })
        XCTAssertEqual(seconds, Set(0..<86_400))
        XCTAssertTrue(report.description.contains("… 86397 more"))
        XCTAssertLessThan(report.description.utf8.count, 4_096)
        let detail = try report.startingSnapshotDescriptions(upTo: 5)
        XCTAssertEqual(detail, report.startingSnapshots.prefix(5).map(clock.describeForReport))
        XCTAssertEqual(try report.startingSnapshotDescriptions(upTo: 0), [])
    }
}
