@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import Testing

struct HeldRequestTests {
    @Test(arguments: [ServicePayment.Receipt.approved, .declined])
    func oneGatewayCallPerPayment(_ receipt: ServicePayment.Receipt) throws {
        let calls = ServiceCalls()
        var payment = try ServicePayment.makeMachine()
        var commits = 0
        var events = [ServicePayment.Said]()
        func drive(_ action: ServicePayment.Action?) throws -> Bool {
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

        let question = try #require(questions.first)
        #expect(!calls.give(42, for: question))
        #expect(!ServiceCalls().give(receipt, for: question))
        try #require(calls.give(receipt, for: question))
        #expect(!calls.give(receipt, for: question))
        #expect(try drive(nil))
        #expect(events == [receipt == .approved ? .paid : .declined])
        let settled = try payment._systemModel()
        #expect(commits > sent)
        #expect(!settled.paying)
        #expect(settled.paid == (receipt == .approved))
        #expect(settled.declined == (receipt == .declined))
        #expect(calls.takeQuestions().isEmpty)
        #expect(try drive(.pay))
        let next = calls.takeQuestions()
        #expect(next.map(\.site) == [site])
        #expect(!calls.give(receipt, for: question))
        let replacement = try #require(next.first)
        try #require(calls.give(receipt, for: replacement))
        #expect(try drive(nil))
        #expect(events.count == 2)
    }

    @Test(arguments: [true, false])
    func aLinkedTurnWaitsForItsOwnReply(_ answer: Bool) throws {
        let root = try WideBudgetOwner.Interleaving.makeMachine(configuration: .init(alternatives: 2, wrongReplyAt: -1))
        var client = try root._liveState.client
        let first = try #require(client._turnList.first)
        let ready = _ownedIdentity(client)
        let started = client._take(first)
        try #require(started)
        let messages = client._said
        try #require(messages.count == 1)
        guard case ._ask_service(.ask, let address) = messages[0] else {
            Issue.record("The request must carry ask and its original return address")
            return
        }
        client._said = []
        let pending = _ownedIdentity(client)
        #expect(pending != ready)
        #expect(address.service == "service")
        #expect(address.operation == "ask")
        let blocked = client._take(first)
        #expect(!blocked)
        #expect(client._said.isEmpty)
        #expect(_ownedIdentity(client) == pending)
        let reply = try _linkedResult(answer, operation: address.operation)
        let input = WideBudgetClient._Input._answer(reply, address)
        let accepted = client._apply(input)
        try #require(accepted)
        #expect(client._said.isEmpty)
        let resumed = _ownedIdentity(client)
        #expect(resumed != pending)
        let stale = client._apply(input)
        #expect(!stale)
        #expect(_ownedIdentity(client) == resumed)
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
        let root = try WideBudgetOwner.Interleaving.makeMachine(configuration: .init(alternatives: 2, wrongReplyAt: -1))
        var client = try root._liveState.client
        let site = try #require(client._turnList.first)
        let took = client._take(site)
        try #require(took)
        try #require(client._said.count == 1)
        guard case ._ask_service(.ask, let address) = client._said[0] else {
            Issue.record("Expected one request to the service")
            return
        }
        let pending = _ownedIdentity(client)
        let retry = client._take(site)
        #expect(!retry)
        #expect(_ownedIdentity(client) == pending)
        try #require(client._said.count == 1)
        guard case ._ask_service(.ask, let original) = client._said[0] else {
            Issue.record("A blocked turn must leave the pending request intact")
            return
        }
        #expect(original == address)
        #expect(!client.accepted && !client.finished)
    }
}
