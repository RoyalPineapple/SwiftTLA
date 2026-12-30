@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import Testing

struct HeldRequestTests {
    @Test(arguments: [ServicePayment.Receipt.approved, .declined])
    func oneGatewayCallPerPayment(_ receipt: ServicePayment.Receipt) throws {
        let calls = ServiceCalls()
        var payment = try ServicePayment(configuredWith: .init())
        var commits = 0
        var events = [ServicePayment.Said]()
        func drive(_ action: ServicePayment.Action?) throws {
            try MachineRun.run(&payment, input: action, services: calls, everyStep: true) { batch, _ in
                commits += 1
                events.append(contentsOf: batch)
            }
        }

        try drive(.pay)
        let questions = calls.takeQuestions()
        let site = try #require(questions.first?.site)
        #expect(questions.count == 1)
        #expect(commits > 0)
        let started = try payment._systemModel()
        #expect(started.paying && !started.paid && !started.declined)
        let waiting = payment.snapshot
        let sent = commits
        try drive(nil)
        #expect(payment.snapshot == waiting)
        #expect(commits == sent)
        #expect(calls.takeQuestions().isEmpty)
        #expect(events.isEmpty)

        let question = try #require(questions.first)
        #expect(!calls.give(42, for: question))
        #expect(!ServiceCalls().give(receipt, for: question))
        try #require(calls.give(receipt, for: question))
        #expect(!calls.give(receipt, for: question))
        try drive(nil)
        #expect(events == [receipt == .approved ? .paid : .declined])
        let settled = try payment._systemModel()
        #expect(commits > sent)
        #expect(!settled.paying)
        #expect(settled.paid == (receipt == .approved))
        #expect(settled.declined == (receipt == .declined))
        #expect(calls.takeQuestions().isEmpty)
        try drive(.pay)
        let next = calls.takeQuestions()
        #expect(next.map(\.site) == [site])
        #expect(!calls.give(receipt, for: question))
        let replacement = try #require(next.first)
        try #require(calls.give(receipt, for: replacement))
        try drive(nil)
        #expect(events.count == 2)
    }

    @Test func aLinkedTurnWaitsForItsOwnReply() throws {
        let root = try _CheckedSubject<WideBudgetOwner>(configuredWith: .init(alternatives: 2, wrongReplyAt: 1))
        let ready = try root._systemModelForStep().client
        let requests = try root.steps()
        try #require(requests.count == 1)
        let send = requests[0]
        let waiting = send.successor
        let pending = try waiting._systemModelForStep().client
        #expect(_ownedIdentity(pending) != _ownedIdentity(ready))
        #expect(!pending.accepted && !pending.finished)
        let queue = waiting.snapshot.queues.flatMap(\.pending)
        try #require(queue.count == 1)
        let address = try #require(queue[0].address)
        #expect(address.service == "service" && address.operation == "ask")
        #expect(address.path == ["client"])
        let lease = try #require(queue[0].lease)
        let before = waiting.snapshot
        #expect(try waiting.successors(for: send.action).isEmpty)
        #expect(waiting.snapshot == before)
        #expect(waiting.snapshot.queues.flatMap(\.pending).first?.address == address)

        let replies = try waiting.steps()
        try #require(replies.count == 2)
        var answers: [Bool] = []
        for response in replies {
            let messages = response.successor.snapshot.queues.flatMap(\.pending)
            try #require(messages.count == 1)
            let reply = messages[0]
            #expect(reply.lease == lease)
            let answer = try reply.value(as: Bool.self)
            answers.append(answer)
            let value = WideBudgetService.StepReply.ask(answer)
            var waitingClient = pending
            for other: any Sendable in [GuardedReplyService.StepReply.reserve(answer), answer] as [any Sendable] {
                #expect(throws: TransitionEffectError.invalidRequest) {
                    try WideBudgetClient._SwiftTLASystem._receive(other, address: address, on: &waitingClient)
                }
                #expect(_ownedIdentity(waitingClient) == _ownedIdentity(pending))
            }
            try WideBudgetClient._SwiftTLASystem._receive(value, address: address, on: &waitingClient)
            let delivered = try response.successor.steps()
            try #require(delivered.count == 1)
            let resumed = delivered[0].successor
            #expect(resumed.snapshot.queues.flatMap(\.pending).isEmpty)
            #expect(resumed.snapshot.leases.disposition(lease) == .invalid)
            var client = try resumed._systemModelForStep().client
            let identity = _ownedIdentity(client)
            #expect(identity != _ownedIdentity(pending))
            #expect(identity == _ownedIdentity(waitingClient))
            do {
                try WideBudgetClient._SwiftTLASystem._receive(value, address: address, on: &client)
                Issue.record("A second reply cannot resume a completed request")
            } catch TransitionEffectError.invalidRequest {}
            #expect(_ownedIdentity(client) == identity)
            if !client.finished {
                let continuation = try resumed.steps()
                try #require(continuation.count == 1)
                client = try continuation[0].successor._systemModelForStep().client
            }
            #expect(client.finished)
            #expect(client.accepted == answer)
        }
        #expect(answers == [false, true])
    }
}
