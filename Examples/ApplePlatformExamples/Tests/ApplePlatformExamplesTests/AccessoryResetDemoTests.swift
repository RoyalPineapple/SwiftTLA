@testable import AccessoryReset
import SwiftTLA
import XCTest

final class AccessoryResetDemoTests: XCTestCase {
    func testDemoReplaysTheFailureAndChecksTheRepairedSnapshot() throws {
        var demo = try AccessoryResetDemo()
        let before = demo.machine.interleaving.snapshot
        XCTAssertFalse(demo.canReplay)

        try demo.check()
        let first = try XCTUnwrap(demo.lastCheck)
        XCTAssertEqual(first.startingSnapshots, [before])
        XCTAssertEqual(first.coverage.stopReason, .counterexample)
        XCTAssertEqual(first.coverage.propertyResults[.AccessoryNeedsPower]?.observed, .violated)
        XCTAssertEqual(first.coverage.selectionSummary, .failed)
        guard case .counterexample(let witness) = first.outcome else { return XCTFail(first.description) }
        let location = try XCTUnwrap(witness.invariantLocation(for: .AccessoryNeedsPower))
        XCTAssertTrue(location.file.hasSuffix("AccessoryResetPair.swift"))
        XCTAssertTrue(demo.canReplay)

        try demo.replayFailure()
        XCTAssertEqual(demo.machine.interleaving.snapshot, try XCTUnwrap(witness.trace.last).state)
        XCTAssertFalse(demo.machine.state.hub.powered)
        XCTAssertTrue(demo.machine.state.accessory.connected)
        XCTAssertFalse(demo.canReplay)

        try demo.check()
        let alreadyFailed = try XCTUnwrap(demo.lastCheck)
        guard case .counterexample(let initialViolation) = alreadyFailed.outcome else { return XCTFail(alreadyFailed.description) }
        XCTAssertEqual(initialViolation.trace.count, 1)
        XCTAssertFalse(demo.canReplay)

        try demo.send(.hub(.installResetNotice))
        XCTAssertTrue(demo.machine.state.hub.sendsResetNotice)
        XCTAssertFalse(demo.machine.state.accessory.connected)
        XCTAssertFalse(demo.canInstallResetNotice)
        let repaired = demo.machine.interleaving.snapshot

        try demo.check()
        let second = try XCTUnwrap(demo.lastCheck)
        for report in [first, second] {
            XCTAssertEqual(report.coverage.searchIdentity, .fullSnapshot)
            XCTAssertEqual(report.coverage.context.startingSelection, .currentSnapshot)
            XCTAssertEqual(report.coverage.maximumStates, AccessoryResetDemo.stateLimit)
            XCTAssertEqual(report.checking.properties, [.AccessoryNeedsPower])
            XCTAssertNil(report.coverage.deadlockResult)
        }
        XCTAssertEqual(second.startingSnapshots, [repaired])
        XCTAssertEqual(second.coverage.stopReason, .exhausted)
        XCTAssertEqual(second.coverage.propertyResults[.AccessoryNeedsPower]?.observed, .satisfied)
        XCTAssertEqual(second.coverage.selectionSummary, .metWithinScope)
        XCTAssertFalse(demo.canReplay)
    }

    func testRejectedConnectDoesNotChangeTheSnapshotOrInvalidateReplay() throws {
        var demo = try AccessoryResetDemo()
        try demo.check()
        let before = demo.machine.interleaving.snapshot
        let state = demo.machine.state

        XCTAssertThrowsError(try demo.send(.accessory(.connect))) { error in
            XCTAssertEqual(error as? PairedMachineError, .undeliveredMessage)
        }
        XCTAssertEqual(demo.machine.interleaving.snapshot, before)
        XCTAssertEqual(demo.machine.state, state)
        XCTAssertTrue(demo.canReplay)
    }
}
