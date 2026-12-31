@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import Testing

/// Two models checked together as members of one model: a claim over both, a defect that only the two together show,
/// fair wires, and full wires that leave nothing to do.
struct CheckingMachinesTogetherTests {
    private func actions<Machine: StateMachine>(_ report: CheckReport<Machine>) -> [Machine.Action]? {
        guard case .counterexample(let witness) = report.outcome else { return nil }
        return witness.transitions.compactMap(\.action)
    }

    @Test("a claim over both members and the built-in queue check hold on the model that holds them")
    func ruleOverBothMembersHolds() throws {
        let report = try _CheckedSubject<LendingCounter>(configuredWith: .init()).checkReport(
            properties: [.heldBookNeedsLoan, .NoQueueOverfill, .NoUnacceptedMessage, .borrower(.canHold),
                         .desk(.canOpen)],
            checkDeadlock: false, maximumStates: 10_000)
        guard case .exhausted = report.outcome else {
            Issue.record("\(report)")
            return
        }
        // Each member's own goal is still checked, under the member's role.
        for goal in [_CheckedSubject<LendingCounter>.Property.borrower(.canHold), .desk(.canOpen)] {
            guard case .reached? = report.goals[goal] else {
                Issue.record("\(goal) in \(report)")
                continue
            }
        }
        #expect(report.description.contains("heldBookNeedsLoan"))
        #expect(report.description.contains("NoQueueOverfill"))
        #expect(report.description.contains("NoUnacceptedMessage"))
    }

    @Test("a member that refuses the message at the front of its door fails the built-in check at that message")
    func refusedMessageFails() throws {
        // The forgetful desk refuses `close` when it is closed: the message would wait for good and hold back every
        // message behind it.
        let report = try _CheckedSubject<ForgetfulLendingCounter>(configuredWith: .init()).checkReport(
            properties: [.NoUnacceptedMessage], checkDeadlock: false, maximumStates: 10_000)
        #expect(actions(report) == [.close])
        #expect(report.description.contains("NoUnacceptedMessage"))
    }

    @Test("a missing effect passes the check of each model alone and fails the check of the two together")
    func seededCoordinationDefect() throws {
        let desk = try ForgetfulDesk(configuredWith: .init()).checkReport(
            properties: Set(ForgetfulDesk.Property.allCases), checkDeadlock: false, maximumStates: 1_000)
        let borrower = try LendingBorrower(configuredWith: .init()).checkReport(
            properties: Set(LendingBorrower.Property.allCases), checkDeadlock: false, maximumStates: 1_000)
        let together = try _CheckedSubject<ForgetfulLendingCounter>(configuredWith: .init()).checkReport(
            properties: [.heldBookNeedsLoan], checkDeadlock: false, maximumStates: 10_000)

        guard case .exhausted = desk.outcome, case .exhausted = borrower.outcome else {
            Issue.record("\(desk)\n\(borrower)")
            return
        }
        // The desk lends, then closes without a recall: the borrower still waits for a book of a closed desk.
        // The book is lent while the desk is open; the desk's close then says only `notice`, never `recall`.
        #expect(actions(together) == [
            .open, .ask, .deliver_self__send_desk, .close, .deliver_self__send_desk, .deliver_desk_outputs,
            .deliver_self__send_desk, .deliver_desk_outputs,
        ])
        #expect(together.description.contains("heldBookNeedsLoan"))
    }

    @Test("A pending recall returns the book even with two opens waiting at the desk")
    func recallNeedsNoInboxSlot() throws {
        var counter = try _CheckedSubject<LendingCounter>(configuredWith: .init())
        try counter.step(.ask)
        try counter.step(.open)
        try counter.step(.received)
        try counter.step(.deliver_self__send_desk)
        try counter.step(.open)
        // The borrower can only say dropOff during a recall. Its unrelated
        // request handler would send to the full inbox.
        #expect(counter.snapshot.queues.map(\.pending.count) == [1, 2])
        #expect(try counter._systemModel().borrower.phase == .holding)
        #expect(try counter.isEnabled(.deliver_desk_outputs))
        try counter.step(.deliver_desk_outputs)
        #expect(counter.snapshot.queues.map(\.pending.count) == [0, 2])
        #expect(try counter._systemModel().borrower.phase == .idle)
    }

    @Test("a waiting delivery does happen: a recall always arrives, because every wire is weakly fair")
    func deliveryIsFair() throws {
        let report = try _CheckedSubject<LendingCounter>(configuredWith: .init()).checkReport(
            properties: [.recallArrives], checkDeadlock: false, maximumStates: 10_000)

        guard case .exhausted = report.outcome else {
            Issue.record("\(report)")
            return
        }
        #expect(report.coverage.propertyResults[.recallArrives]?.observed == .satisfied)
        #expect(report.coverage.context.wireQueueCapacity == 2)
        // The only fairness is the wires': the desk's outputs and its door, each weakly.
        #expect(report.effectiveFairness?.map(\.name) == ["deliver_desk_outputs", "deliver_self__send_desk"])
        #expect(report.coverage.effectiveFairness?.allSatisfy { !$0.isStrong } == true)
    }

    @Test("two full wires whose deliveries each need room on the other wire are a deadlock the check reports")
    func fullWiresDeadlock() throws {
        let report = try _CheckedSubject<StuckRally>(configuredWith: .init())
            .checkReport(properties: [], checkDeadlock: true, maximumStates: 1_000)

        // The server's door holds a second serve, which the server refuses, and the returner's door and outputs fill
        // up; each waiting ball needs room at a full door. Nothing can move and nothing can be sent.
        #expect(actions(report) == [
            .serve, .serve, .returnerHit, .returnerHit, .deliver_self__send_server, .serve, .deliver_self__send_returner,
            .returnerHit, .deliver_self__send_returner, .returnerHit,
        ])
        #expect(report.coverage.deadlockResult?.observed == .violated)
        #expect(try #require(report.coverage.context.traversal?.queueCapacityRejections) > 0)
        #expect(report.description.contains("DEADLOCK"))
    }
}
