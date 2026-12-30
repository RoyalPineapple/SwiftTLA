@testable import CheckFixtures
@testable import SwiftTLA
import SwiftTLATesting
import Testing

struct DirectedCallsTests {
    @Test("Store claims can observe a serviced request before its caller receives the answer")
    func pendingReply() throws {
        let start = try _CheckedSubject<Store>(configuredWith: .init())
        let starts = try start.steps()
        try #require(starts.count == 2)
        for send in starts {
            // Keep the installed service and physical request fixed. Only
            // the owned caller's suspended process distinguishes these keys.
            let suspended = send.successor.snapshot
            var reset = suspended
            try reset.install(start.snapshot.members)
            #expect(reset.queues == suspended.queues)
            #expect(reset.owner != suspended.owner)
            #expect(Set([reset, suspended]).count == 2)
            let restored = try send.successor._systemStored(send.successor._systemModelForStep())
            #expect(Set([suspended, restored.snapshot]).count == 1)

            let choices = try send.successor.steps()
            let served = try #require(choices.first { !$0.successor.snapshot.queues[1].pending.isEmpty })
            #expect(served.successor.snapshot.queues.map(\.pending.count) == [0, 1])
            let model = try served.successor._systemModel()
            #expect(!model.checkout.answered && !model.warehouse.answered)
            let failures = try served.successor.violatedInvariants(checking: [.noDoubleAllocation, .successRequiresAnswer], atLevel: 2)
            #expect(failures.isEmpty)
        }
    }

    @Test("An ordinary event and its directed return share one pending outbox")
    func mixedOutbox() throws {
        typealias Machine = _CheckedSubject<MeterOwner>
        let start = try Machine(configuredWith: .init(factor: 3))
        let sent = try advanceMeter(start)
        let captured = try #require(sent.snapshot.queues[1].pending.first?.lease)
        guard case .bound(let asked, _) = try sent._systemModelForStep().$service.binding else {
            Issue.record("The request must belong to the installed service")
            return
        }
        let inbox = asked.inbox
        #expect(asked.receiver.factor == 3 && asked.outbox.pending.isEmpty)
        let request = try #require(inbox.pending.first)
        #expect(request.ticket == captured.address.ticket)
        #expect(try MeterService._deliveryAction(request.input) == .measure(sample: 2))
        #expect(sent.snapshot.leases.disposition(captured) == .resume)
        let served = try advanceMeter(sent)
        #expect(served.snapshot.queues.map(\.pending.count) == [2, 0])
        #expect(served.snapshot.queues[0].pending.map(\.baseName) == ["measured", "_return_measure"])
        guard case .bound(let answered, _) = try served._systemModelForStep().$service.binding else {
            Issue.record("The answer must belong to the same installed service")
            return
        }
        #expect(answered.inbox.pending.isEmpty && asked.inbox.pending.count == 1)
        let outbox = answered.outbox
        try #require(outbox.pending.count == 2)
        guard case .event(.measured(value: 6)) = outbox.pending[0],
              case .reply(let issued, _) = outbox.pending[1] else {
            Issue.record("Expected an event followed by its directed reply")
            return
        }
        #expect(issued == captured.address.ticket)
        let batch = served.snapshot.queues[0].pending
        try #require(batch.count == 2)
        #expect(batch[0].lease == nil)
        #expect(try batch[0].value(as: MeterService.Output.self) == .measured(value: 6))
        #expect(batch[1].lease == captured)
        #expect(try batch[1].value(as: Int.self) == 6)
        let waiting = try served._systemModel()
        #expect(waiting.events == 0 && !waiting.client.firstReceived)
        let passed = try advanceMeter(served)
        #expect(passed.snapshot.queues.map(\.pending.count) == [1, 0])
        let event = try passed._systemModel()
        #expect(event.events == 1 && event.sum == 6 && !event.client.firstReceived)
        #expect(passed.snapshot.leases.disposition(captured) == .resume)
        let received = try advanceMeter(passed)
        #expect(received.snapshot.leases.disposition(captured) == .invalid)
        #expect(try received._systemModel().events == 1)
        for state in [served, passed] {
            let failures = try state.violatedInvariants(checking: [.orderedReplies, .firstReplyCorrect], atLevel: 2)
            #expect(failures.isEmpty)
        }
    }

    private func advanceMeter(_ machine: _CheckedSubject<MeterOwner>) throws -> _CheckedSubject<MeterOwner> {
        let steps = try machine.steps()
        try #require(steps.count == 1)
        let step = try #require(steps.first)
        return step.successor
    }

    @Test("The result uses the value at the return point and requires a waiting caller")
    func results() throws {
        let start = try Inventory(configuredWith: .init())
        let first = try #require(try start.inputBindings(for: .reserve).first)
        #expect(try first.requests.first?.value(as: Bool.self) == true)
        #expect(first.member.available == false)
        let second = try #require(try first.member.inputBindings(for: .reserve).first)
        #expect(try second.requests.first?.value(as: Bool.self) == false)
        var door = LinkedDoor(Inventory(), role: .member(0, "inventory"))
        #expect(throws: LinkedDoorError.requiresCaller) { try door.send(.reserve) }
    }

    @Test("Named and implicit callers can share the last unit")
    func mixed() async throws {
        let report = try await #check(MixedStore.self)
        #expect(report.claims["noDoubleAllocation"] == .held)
        #expect(report.claims["exactlyOneAfterBothAnswers"] == .held)
        #expect(report.claims["completed"] == .held)
        #expect(report.claims["checkoutWins"] == .reached)
        #expect(report.claims["warehouseWins"] == .reached)
    }

    @Test("Either client can take the last unit and both receive exactly one answer")
    func store() async throws {
        let report = try await #check(Store.self)
        #expect(report.linkedRoles?.first?.fallback == "selected evidence requires concrete states")
        #expect(report.claims["noDoubleAllocation"] == .held)
        #expect(report.claims["successRequiresAnswer"] == .held)
        #expect(report.claims["exactlyOneAfterBothAnswers"] == .held)
        #expect(report.claims["completed"] == .held)
        #expect(report.claims["checkoutWins"] == .reached)
        #expect(report.claims["warehouseWins"] == .reached)
        #expect(_CheckedSubject<Store>.capacities == [2, 2])
        for winner in ["checkoutWins", "warehouseWins"] {
            let witness = try #require(report.witnesses[winner])
            #expect(witness.steps.count == 9)
        }
    }
}

extension DirectedCallsTests {
    @Test("Equal requests from two instances cannot exchange their answers during replay")
    func identical() async throws {
        let report = try await #check(TwoCounters.self)
        #expect(report.claims["oneWinner"] == .held)
        #expect(report.claims["exactlyOneAfterBothAnswers"] == .held)
        #expect(report.claims["completed"] == .held)
        let machine = try _CheckedSubject<TwoCounters>(configuredWith: .init())
        for (claim, winner, loser) in [("firstWins", "first", "second"), ("secondWins", "second", "first")] {
            let witness = try #require(report.witnesses[claim])
            var turns = witness.steps.compactMap(\.turn)
            let messages = turns.flatMap(\.events.delivered)
            #expect(messages.filter { $0.effect == "reserve" }.map(\.sender) == [winner, loser])
            let answers = messages.filter { $0.sender == "inventory" }
            #expect(answers.map(\.receiver) == [winner, loser])
            #expect(answers.map(\.arguments) == [[.bool(true)], [.bool(false)]])
            let property = try #require(_CheckedSubject<TwoCounters>.Property.allCases.first {
                _CheckedSubject<TwoCounters>.formalPropertyNames[$0] == claim
            })
            try type(of: machine).verify(initial: [machine], property: property, turns: turns)
            let index = try #require(turns.firstIndex { $0.events.delivered.first?.sender == "inventory" })
            let original = turns[index]
            var changed = original.events
            let hop = try #require(changed.delivered[0].address?.hops.first)
            changed.delivered[0].address?.hops[0] = .init(role: loser, requirement: hop.requirement, copy: hop.copy)
            turns[index] = original.replacingEvents(changed)
            try expectTurnMismatch(at: index) {
                try type(of: machine).verify(initial: [machine], property: property, turns: turns)
            }
        }
    }
}

extension DirectedCallsTests {
    @Test("An implicit and a named client can each reserve from independent inventories")
    func independentInventories() async throws {
        let report = try await #check(IndependentInventoryStore.self)
        #expect(report.claims["untouchedUntilAnswered"] == .held)
        #expect(report.claims["bothWin"] == .reached)
        #expect(_CheckedSubject<IndependentInventoryStore>.capacities == [1, 1, 1, 1])
        let witness = try #require(report.witnesses["bothWin"])
        #expect(witness.steps.count == 9)
        let deliveries = witness.steps.compactMap(\.turn).flatMap(\.events.delivered)
        #expect(deliveries.filter { $0.sender == "checkoutInventory" }.map(\.receiver) == ["checkout"])
        #expect(deliveries.filter { $0.sender == "warehouseInventory" }.map(\.receiver) == ["warehouse"])
    }

    @Test("A delivered zero is a value and the other branch completes with both result slots filled")
    func zeroResult() async throws {
        let report = try await #check(MeterOwner.self, configuration: .init(factor: 0))
        #expect(report.claims["firstReplyCorrect"] == .held)
        #expect(report.claims["orderedReplies"] == .held)
        #expect(report.claims["completed"] == .reached)
        let witness = try #require(report.witnesses["completed"])
        let messages = witness.steps.compactMap(\.turn).flatMap(\.events.delivered)
        #expect(messages.filter { $0.effect == "measure" }.map(\.arguments) == [[.int(2)], [.int(4)]])
        let replies = messages.filter { $0.receiver == "client" }
        #expect(replies.map(\.arguments) == [[.int(0)], [.int(0)]])
        #expect(replies.compactMap(\.address).count == 2)
        #expect(replies.first?.address?.site != replies.last?.address?.site)
    }

    @Test("Repeated typed calls retain live locals, route events to the owner, and commit resumed writes atomically")
    func repeatedTypedCalls() async throws {
        let report = try await #check(MeterOwner.self, configuration: .init(factor: 3))
        #expect(report.claims["orderedReplies"] == .held)
        #expect(report.claims["firstReplyCorrect"] == .held)
        #expect(report.claims["completed"] == .reached)
        let witness = try #require(report.witnesses["completed"])
        let messages = witness.steps.compactMap(\.turn).flatMap(\.events.delivered)
        #expect(messages.filter { $0.effect == "measure" }.map(\.arguments) == [[.int(2)], [.int(3)]])
        #expect(messages.filter { $0.effect == "measured" }.map(\.arguments) == [[.int(6)], [.int(9)]])
        #expect(messages.filter { $0.sender == "service" }.map(\.receiver) == ["self", "client", "self", "client"])
        let concrete = try await #check(MeterOwner.self, configuration: .init(factor: 3), maximumStates: 100)
        #expect(concrete.claims["completed"] == .reached)
        #expect(concrete.witnesses["completed"]?.steps.count == witness.steps.count)
    }
}
