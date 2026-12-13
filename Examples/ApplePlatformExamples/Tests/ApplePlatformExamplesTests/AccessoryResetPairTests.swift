@testable import AccessoryReset
import SwiftTLA
import XCTest

final class AccessoryResetPairTests: XCTestCase {
    func testMissingResetNoticeReplaysAndInstallingItRepairsThePair() throws {
        typealias App = AccessoryResetPair.Machine
        let selected: Set<App.Property> = [.AccessoryNeedsPower]
        let stateLimit = 128
        var broken = try App.makeMachine()
        let report = try broken.checkReport(properties: selected, checkDeadlock: false, maximumStates: stateLimit)
        XCTAssertEqual(report.startingSnapshots, [broken.interleaving.snapshot])
        XCTAssertEqual(report.coverage.stopReason, .counterexample)
        XCTAssertEqual(report.coverage.propertyResults[.AccessoryNeedsPower]?.observed, .violated)
        guard case .counterexample(let witness) = report.outcome else { return XCTFail(report.description) }
        XCTAssertEqual(witness.violations, [.invariant(.AccessoryNeedsPower)])
        let steps = try witness.transitions.map { try XCTUnwrap($0.action) }
        XCTAssertEqual(steps.count, 4)
        XCTAssertEqual(Set(steps.prefix(2)), [.hub_powerOn, .accessory_connect])
        XCTAssertEqual(Array(steps.suffix(2)), [.deliver_accessory_requestLink, .hub_reset])

        // The interleaving exposes the delivery as a public action. The app pair delivers it during send.
        let replay = try witness.replay(from: broken.interleaving)
        XCTAssertEqual(replay.dispatch, .publicSend)
        let events: [App.Action] = [.hub(.powerOn), .accessory(.connect), .hub(.reset)]
        for event in events { try broken.send(event) }
        XCTAssertEqual(broken.interleaving.snapshot, replay.machine.snapshot)
        XCTAssertFalse(broken.state.hub.powered)
        XCTAssertTrue(broken.state.accessory.connected)

        // Installing after the failure must also clear the old connection.
        try broken.send(.hub(.installResetNotice))
        XCTAssertFalse(broken.state.accessory.connected)
        XCTAssertFalse(broken.state.hub.powered)

        var repaired = try App.makeMachine()
        try repaired.send(.hub(.installResetNotice))
        XCTAssertEqual(broken.interleaving.snapshot, repaired.interleaving.snapshot)
        let recheck = try repaired.checkReport(properties: selected, checkDeadlock: false, maximumStates: stateLimit)
        XCTAssertEqual(recheck.startingSnapshots, [repaired.interleaving.snapshot])
        XCTAssertEqual(recheck.coverage.context.startingSelection, .currentSnapshot)
        XCTAssertEqual(recheck.coverage.searchIdentity, .fullSnapshot)
        XCTAssertEqual(recheck.coverage.maximumStates, stateLimit)
        XCTAssertEqual(recheck.coverage.stopReason, .exhausted)
        XCTAssertEqual(recheck.coverage.propertyResults[.AccessoryNeedsPower]?.observed, .satisfied)
        guard case .exhausted(let graph) = recheck.outcome else { return XCTFail(recheck.description) }
        XCTAssertEqual(graph.initialStates, [repaired.interleaving.snapshot])
        XCTAssertTrue(graph.safetyViolations.isEmpty)

        for event in events { try repaired.send(event) }
        XCTAssertFalse(repaired.state.hub.powered)
        XCTAssertFalse(repaired.state.accessory.connected)
    }

    func testRejectedDeliveryLeavesBothParticipantsAndTheirQueuesUntouched() throws {
        var app = try AccessoryResetPair.Machine.makeMachine()
        let state = app.state
        let snapshot = app.interleaving.snapshot
        XCTAssertTrue(try app.isEnabled(.accessory(.connect)))
        XCTAssertEqual(waitingRoles(app.interleaving), [])

        // The accessory step can enqueue before the unpowered hub refuses delivery.
        var pending = app.interleaving
        try pending.send(.accessory_connect)
        XCTAssertFalse(pending.state.hubPowered)
        XCTAssertTrue(pending.state.accessoryConnected)
        XCTAssertEqual(waitingRoles(pending), ["accessory"])
        XCTAssertFalse(try pending.isEnabled(.deliver_accessory_requestLink))
        try pending.send(.hub_powerOn)
        XCTAssertTrue(try pending.isEnabled(.deliver_accessory_requestLink))
        try pending.send(.deliver_accessory_requestLink)
        XCTAssertEqual(waitingRoles(pending), [])
        XCTAssertFalse(try pending.isEnabled(.deliver_accessory_requestLink))

        XCTAssertThrowsError(try app.send(.accessory(.connect))) { error in
            XCTAssertEqual(error as? PairedMachineError, .undeliveredMessage)
        }
        XCTAssertEqual(app.state, state)
        XCTAssertEqual(app.interleaving.snapshot, snapshot)
        XCTAssertEqual(waitingRoles(app.interleaving), [])
    }

    func testSettledResetMatchesTheInterleavingAcrossThePendingNotice() throws {
        var app = try AccessoryResetPair.Machine.makeMachine()
        try app.send(.hub(.installResetNotice))
        try app.send(.hub(.powerOn))
        try app.send(.accessory(.connect))
        XCTAssertEqual(waitingRoles(app.interleaving), [])

        var path = app.interleaving
        try path.send(.hub_reset)
        XCTAssertFalse(path.state.hubPowered)
        XCTAssertTrue(path.state.accessoryConnected)
        XCTAssertEqual(waitingRoles(path), ["hub"])
        // The intermediate state fails the every-step rule. This invariant is scoped to quiet arrivals.
        XCTAssertTrue(try path.violatedInvariants(checking: [.AccessoryNeedsPower], atLevel: 2).isEmpty)

        try path.send(.deliver_hub_linkLost)
        XCTAssertEqual(waitingRoles(path), [])
        XCTAssertFalse(path.state.accessoryConnected)
        XCTAssertTrue(try path.violatedInvariants(checking: [.AccessoryNeedsPower], atLevel: 3).isEmpty)

        try app.send(.hub(.reset))
        XCTAssertEqual(app.interleaving.snapshot, path.snapshot)
    }

    private func waitingRoles(_ machine: AccessoryResetPair.Interleaving) -> Set<String> {
        let description = machine.describeForReport(machine.snapshot)
        return Set(["hub", "accessory"].filter { description.contains(" · \($0) sent ") })
    }
}
