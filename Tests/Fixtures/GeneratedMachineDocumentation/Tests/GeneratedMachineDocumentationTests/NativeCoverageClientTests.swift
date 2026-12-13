import GeneratedMachineDocumentation
import SwiftTLA
import XCTest

final class NativeCoverageClientTests: XCTestCase {
    func testHiddenHistorySeparatesRepresentativeCoverageFromTheFullFinding() throws {
        typealias Machine = ViewedHistoryReport.Machine
        let scenario = Machine.ValidationScenario.run("phaseOnly", checking: [.historyBelowTwo],
            deadlock: nil, view: .phaseKey)
        let reduced = try scenario.checkReport(maximumStates: 3)
        let coverage = reduced.coverage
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
        XCTAssertTrue(coverage.omittedProperties.contains(.historyAtZero))
        XCTAssertEqual(coverage.selectionSummary, .metWithinScope)
        XCTAssertTrue(reduced.description.contains("scoped to retained representatives"))
        XCTAssertTrue(reduced.description.contains("Checks omitted · historyAtZero"))

        for expectsViolation in [false, true] {
            let checked: Set<Machine.Property> = expectsViolation ? [] : [.historyBelowTwo]
            let expected: Set<Machine.Property> = expectsViolation ? [.historyBelowTwo] : []
            let full = try Machine.ValidationScenario.run("fullHistory", checking: checked,
                expectingViolations: expected, deadlock: nil).checkReport(maximumStates: 3)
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
        }
    }

    func testMidnightSeparatesAnInteractionFailureFromTheSearchStop() throws {
        let scenario = try XCTUnwrap(try BrokenMidnightReport.Machine.validationScenarios().first { $0.name == "midnight" })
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

    func testClockDefaultDescriptionBoundsTheStartPreview() throws {
        let report = try ClockChecks.clockSafety.checkReport(maximumStates: 1)
        XCTAssertEqual(report.coverage.stopReason, .stateLimit)
        XCTAssertEqual(report.coverage.startingCandidates, 86_400)
        XCTAssertEqual(report.coverage.context.traversal?.initialIdentities, 1)
        XCTAssertTrue(report.description.contains("… 86397 more"))
        XCTAssertLessThan(report.description.utf8.count, 4_096)
        XCTAssertEqual(try report.startingSnapshotDescriptions(upTo: 5).count, 5)
        XCTAssertEqual(try report.startingSnapshotDescriptions(upTo: 0), [])
    }
}
