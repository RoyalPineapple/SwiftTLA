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

        let full = try Machine.ValidationScenario.run("fullHistory", checking: [],
            expectingViolations: [.historyBelowTwo], deadlock: nil).checkReport(maximumStates: 3)
        XCTAssertEqual(full.coverage.stopReason, .counterexample)
        XCTAssertEqual(full.coverage.searchIdentity, .fullSnapshot)
        XCTAssertEqual(full.coverage.propertyResults[.historyBelowTwo]?.observed, .violated)
        XCTAssertEqual(full.coverage.propertyResults[.historyBelowTwo]?.expected, .violated)
        XCTAssertEqual(full.coverage.selectionSummary, .metWithinScope)
    }

    func testMidnightSeparatesAnInteractionFailureFromTheSearchStop() throws {
        let scenario = try XCTUnwrap(try BrokenMidnightReport.Machine.validationScenarios().first { $0.name == "midnight" })
        let exhausted = try scenario.checkReport(maximumStates: 3)
        XCTAssertEqual(exhausted.coverage.stopReason, .exhausted)
        XCTAssertEqual(exhausted.coverage.propertyResults[.validTime]?.observed, .satisfied)
        XCTAssertEqual(exhausted.coverage.propertyResults[.validTime]?.expected, .satisfied)
        XCTAssertEqual(exhausted.coverage.publicActions.map(\.name), ["midnightRollover"])
        XCTAssertEqual(exhausted.coverage.publicActions.map(\.verdict), [.failed])
        XCTAssertEqual(exhausted.coverage.selectionSummary, .failed)
        XCTAssertTrue(exhausted.description.contains("midnightRollover  failed"))

        let limited = try scenario.checkReport(maximumStates: 1)
        XCTAssertEqual(limited.coverage.stopReason, .stateLimit)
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
