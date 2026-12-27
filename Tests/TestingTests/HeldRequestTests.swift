@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import Testing

struct HeldRequestTests {
    @Test(arguments: [ServicePayment.Receipt.approved, .declined])
    func oneGatewayCallPerPayment(_ receipt: ServicePayment.Receipt) throws {
        let calls = ServiceCalls()
        var payment = try ServicePayment.Machine.makeMachine()
        var commits = 0
        var events = [ServicePayment.Said]()
        func drive(_ action: ServicePayment.Machine.Action?) throws -> Bool {
            try ServiceCalls.$current.withValue(calls) {
                try payment._liveRunOnModel(action, everyStep: true, guarded: true, committed: &commits) { batch, _ in
                    events.append(contentsOf: batch)
                }
            }
        }

        #expect(try drive(.pay))
        let questions = calls.takeQuestions()
        let site = try #require(questions.first?.site)
        #expect(questions.count == 1)
        #expect(commits > 0)
        let started = try payment._systemModel()
        #expect(started.paying && !started.paid && !started.declined)
        let waiting = payment.snapshot
        let sent = commits
        #expect(try drive(nil))
        #expect(payment.snapshot == waiting)
        #expect(commits == sent)
        #expect(calls.takeQuestions().isEmpty)
        #expect(events.isEmpty)

        calls.give(receipt, at: site)
        #expect(try drive(nil))
        #expect(events == [receipt == .approved ? .paid : .declined])
        let settled = try payment._systemModel()
        #expect(commits > sent)
        #expect(!settled.paying)
        #expect(settled.paid == (receipt == .approved))
        #expect(settled.declined == (receipt == .declined))
        #expect(calls.takeQuestions().isEmpty)
        #expect(try drive(.pay))
        #expect(calls.takeQuestions().map(\.site) == [site])
    }

    @Test(arguments: [true, false])
    func aLinkedTurnWaitsForItsOwnReply(_ answer: Bool) throws {
        let root = try WideBudgetOwner.Machine.makeMachine(configuration: .init(alternatives: 2, wrongReplyAt: -1))
        var client = try root._liveState.client
        typealias Own = WideBudgetClient.OwnMachine
        let first = try #require(client._turnList.first)
        let ready = Own._heldMachine(client).snapshot
        let started = client._take(first)
        try #require(started)
        let pending = Own._heldMachine(client).snapshot
        #expect(pending != ready)
        let messages = client._said
        try #require(messages.count == 1)
        guard case ._ask_service(.ask, let address) = messages[0] else {
            Issue.record("The request must carry ask and its original return address")
            return
        }
        client._said = []
        #expect(address.service == "service")
        #expect(address.operation == "ask")
        let blocked = client._take(first)
        #expect(!blocked)
        #expect(client._said.isEmpty)
        #expect(Own._heldMachine(client).snapshot == pending)
        let reply = try _linkedResult(answer, operation: address.operation)
        let input = try #require(WideBudgetClient._linkedAnswered(reply, to: address))
        let accepted = client._apply(input)
        try #require(accepted)
        #expect(client._said.isEmpty)
        let resumed = Own._heldMachine(client).snapshot
        #expect(resumed != pending)
        let stale = client._apply(input)
        #expect(!stale)
        #expect(Own._heldMachine(client).snapshot == resumed)
        #expect(client._said.isEmpty)
        if !client.finished {
            let turns = client._turnList
            let advanced = turns.contains { client._take($0) }
            #expect(advanced)
        }
        #expect(client.finished)
        #expect(client.accepted == answer)
        #expect(client._said.isEmpty)
    }

    @Test func aPendingLinkCannotIssueASecondRequest() throws {
        let root = try WideBudgetOwner.Machine.makeMachine(configuration: .init(alternatives: 2, wrongReplyAt: -1))
        var client = try root._liveState.client
        typealias Own = WideBudgetClient.OwnMachine
        let site = try #require(Own._heldTurns.first)
        func attempt() throws -> (took: Bool, messages: [_LinkedHolding.Sent]) {
            var took = false
            let messages = _LinkedHolding.step(&client) { value in
                took = try Own._heldTake(site, on: &value)
            }
            guard let sent = messages else { throw Refusal(reason: "expected a legal captured turn") }
            return (took, sent)
        }
        let first = try attempt()
        #expect(first.took)
        #expect(first.messages.map(\.role) == ["service"])
        #expect(first.messages.first?.address != nil)
        let pending = Own._heldMachine(client).snapshot
        let retry = try attempt()
        #expect(!retry.took && retry.messages.isEmpty)
        #expect(Own._heldMachine(client).snapshot == pending)
        #expect(!client.accepted && !client.finished)
    }
}
