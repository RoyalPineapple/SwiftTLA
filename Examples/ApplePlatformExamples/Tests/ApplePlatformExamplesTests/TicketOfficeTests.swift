import SwiftTLA
import SwiftTLANativeCompiler
@testable import TicketBooking
import XCTest

final class TicketOfficeTests: XCTestCase {
    func testCheckerFindsDoubleBookingAndReplaysEveryStepOnTheActor() async throws {
        let report = try TicketOfficeDemo.check(configuration: .init(reserveFirst: false))
        print(report)
        guard case .counterexample(let witness) = report.outcome else { return XCTFail(report.description) }
        XCTAssertEqual(witness.violations, [.invariant(.oneSeat)])
        XCTAssertEqual(witness.trace.count, 5)
        let configuration = TicketOffice.Configuration(reserveFirst: false)
        let start = try TicketOffice.Machine.makeMachine(configuration: configuration)
        let replay = try witness.replay(from: start) { try $0.send($1) }
        XCTAssertEqual(replay.machine.state.booked, [1, 2])

        let office = try TicketOffice.Machine.Actor(configuration: configuration)
        for step in witness.trace {
            if let action = step.action { try await office.send(action) }
            let actual = await office.state
            XCTAssertEqual(actual, step.state.state)
        }
    }

    func testReservationExhaustsTheGraphAndEachBuyerCanWin() throws {
        let report = try TicketOfficeDemo.check(configuration: .init(reserveFirst: true))
        print(report)
        guard case .exhausted(let graph) = report.outcome else { return XCTFail(report.description) }
        XCTAssertEqual(report.propertyResults[.oneSeat]?.observed, .satisfied)
        let states = graph.transitions.keys.map { $0.state }
        XCTAssertEqual(states.count, 5)
        XCTAssertEqual(graph.transitions.values.reduce(0) { $0 + $1.count }, 6)
        XCTAssertEqual(Set(states.flatMap { $0.booked }), [1, 2])
        XCTAssertTrue(states.allSatisfy { $0.booked.count + $0.pending.count <= 1 })
    }

    @MainActor
    func testButtonsFollowTheActorForBothBuyersAndBothPaymentResults() async throws {
        let demo = TicketOfficeDemo()
        for first in [1, 2] {
            let other = 3 - first
            try await demo.reset(reserveFirst: true)
            let starts: Set<TicketOffice.Action> = [.begin(buyer: 1), .begin(buyer: 2)]
            XCTAssertEqual(Set(try XCTUnwrap(demo.display).enabled), starts)
            XCTAssertTrue(demo.isEnabled(.begin(buyer: first)))
            try await demo.send(.begin(buyer: first))
            XCTAssertEqual(demo.display?.state.pending, [first])
            XCTAssertTrue(demo.isEnabled(.approve(buyer: first)))
            XCTAssertTrue(demo.isEnabled(.decline(buyer: first)))
            XCTAssertFalse(demo.isEnabled(.begin(buyer: other)))
            XCTAssertFalse(demo.isEnabled(.approve(buyer: other)))

            // A stale click must still fail at the actor, even if it bypasses the disabled button.
            do {
                try await demo.send(.begin(buyer: other))
                XCTFail("Accepted a second hold")
            } catch GeneratedMachineError.noMatchingSuccessor {}
            try await demo.send(.decline(buyer: first))
            XCTAssertEqual(Set(try XCTUnwrap(demo.display).enabled), starts)
            try await demo.send(.begin(buyer: other))
            try await demo.send(.approve(buyer: other))
            let final = try XCTUnwrap(demo.display)
            XCTAssertEqual(final.state.booked, [other])
            XCTAssertTrue(final.state.pending.isEmpty)
            XCTAssertTrue(final.enabled.isEmpty)
        }
    }

    @MainActor
    func testSwitchingPolicyChangesBothLiveButtonsAndChecker() async throws {
        let demo = TicketOfficeDemo()
        for first in [1, 2] {
            let other = 3 - first
            try await demo.reset(reserveFirst: false)
            XCTAssertFalse(demo.reserveFirst)
            XCTAssertEqual(demo.report?.propertyResults[.oneSeat]?.observed, .violated)
            try await demo.send(.begin(buyer: first))
            XCTAssertTrue(demo.isEnabled(.begin(buyer: other)))
            try await demo.send(.begin(buyer: other))
            XCTAssertEqual(demo.display?.state.pending, [1, 2])
            try await demo.send(.approve(buyer: other))
            XCTAssertTrue(demo.isEnabled(.approve(buyer: first)))
            try await demo.send(.approve(buyer: first))
            XCTAssertEqual(demo.display?.state.booked, [1, 2])

            try await demo.reset(reserveFirst: true)
            XCTAssertTrue(demo.reserveFirst)
            XCTAssertNil(demo.lastAction)
            XCTAssertEqual(demo.report?.propertyResults[.oneSeat]?.observed, .satisfied)
            let initial = try XCTUnwrap(demo.display)
            XCTAssertTrue(initial.state.pending.isEmpty && initial.state.booked.isEmpty)
            try await demo.send(.begin(buyer: first))
            XCTAssertFalse(demo.isEnabled(.begin(buyer: other)))
            try await demo.send(.approve(buyer: first))
            XCTAssertEqual(demo.display?.state.booked, [first])
        }
    }

    @MainActor
    func testSteppingTheLiveOfficeFollowsOnlyTheCheckedPrefix() async throws {
        let demo = TicketOfficeDemo()
        try await demo.reset(reserveFirst: false)
        guard case .counterexample(let witness) = demo.report?.outcome else {
            return XCTFail("Expected a double booking")
        }
        XCTAssertEqual(demo.traceIndex, 0)
        XCTAssertEqual(demo.display?.snapshot, witness.transitions.initialSnapshot)
        for step in witness.transitions {
            let action = try XCTUnwrap(demo.nextReplayAction)
            XCTAssertEqual(action, step.action)
            XCTAssertEqual(demo.display?.snapshot, step.before)
            try await demo.send(action)
            XCTAssertEqual(demo.traceIndex, step.id)
            XCTAssertEqual(demo.display?.snapshot, step.after)
        }
        XCTAssertEqual(demo.display?.state.booked, [1, 2])
        XCTAssertNil(demo.nextReplayAction)

        try await demo.reset(reserveFirst: false)
        let first = try XCTUnwrap(demo.nextReplayAction)
        try await demo.send(first)
        guard case .begin(let buyer) = first else { return XCTFail("Expected a purchase") }
        try await demo.send(.decline(buyer: buyer))
        XCTAssertNil(demo.traceIndex)
        XCTAssertNil(demo.nextReplayAction)
        try await demo.reset(reserveFirst: false)
        XCTAssertEqual(demo.traceIndex, 0)
        XCTAssertNotNil(demo.nextReplayAction)
        try await demo.reset(reserveFirst: true)
        XCTAssertNil(demo.traceIndex)
        XCTAssertNil(demo.nextReplayAction)
    }

    /// The authorization callback starts a second purchase before returning the first result.
    private func race(reserveFirst: Bool) async throws -> TicketOffice.State {
        let office = try TicketOffice.PurchaseSession(configuration: .init(reserveFirst: reserveFirst))
        try await office.purchase(for: 1) {
            do {
                try await office.purchase(for: 2) {
                    XCTAssertFalse(reserveFirst, "Bob should not be asked to pay while Alice has the hold")
                    return true
                }
            } catch GeneratedMachineError.noMatchingSuccessor {
                XCTAssertTrue(reserveFirst)
            }
            return true
        }
        return await office.state
    }

    func testActorAcceptsTwoBuyersOnlyWithoutAReservation() async throws {
        let broken = try await race(reserveFirst: false)
        let fixed = try await race(reserveFirst: true)
        XCTAssertEqual(broken.booked, [1, 2])
        XCTAssertEqual(fixed.booked, [1])
        XCTAssertTrue(broken.pending.isEmpty)
        XCTAssertTrue(fixed.pending.isEmpty)
    }

    func testDeclineAndPaymentErrorReleaseTheHold() async throws {
        let office = try TicketOffice.PurchaseSession(configuration: .init(reserveFirst: true))
        try await office.purchase(for: 1) { false }
        do {
            try await office.purchase(for: 2) { throw CancellationError() }
            XCTFail("Payment cancellation should reach the caller")
        } catch is CancellationError {}
        try await office.purchase(for: 1) { true }
        let state = await office.state
        XCTAssertEqual(state.booked, [1])
        XCTAssertTrue(state.pending.isEmpty)
    }

    func testBothPoliciesExportTheSameRule() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/TicketBooking/TicketOffice.swift")
        let compiled = try CompiledModel(contentsOf: file, declarationNamed: "TicketOffice")
        for reserve in [false, true] {
            let scenario = TicketOffice.Machine.ValidationScenario.run("ticket",
                configuration: .init(reserveFirst: reserve), checking: [.oneSeat], deadlock: nil)
            let rendered = try compiled.render(validation: scenario)
            XCTAssertEqual(rendered.checkNames, Set(["oneSeat"]))
            XCTAssertTrue(rendered.tlaBundle.cfg.contains("reserveFirst = " + (reserve ? "TRUE" : "FALSE")),
                          rendered.tlaBundle.cfg)
        }
    }
}
