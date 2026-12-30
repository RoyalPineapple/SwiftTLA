@testable import CheckFixtures
@_spi(SwiftTLABinding) @testable import SwiftTLA
import Testing

struct LocalDeliveryTests {
    private func start(stock: Int, room: Int) throws -> _CheckedSubject<InventoryDriver> {
        let settings = InventoryDriver.Configuration(
            offers: [.take(amount: 0), .take(amount: 1), .take(amount: 2)], tickets: [nil, 7, 9],
            receiver: .init(initial: stock), inbox: .init(capacity: 2), outbox: .init(capacity: room))
        let starts = try _CheckedSubject<InventoryDriver>.initialMachines(configuration: settings)
        try #require(starts.count == 1)
        return try #require(starts.first)
    }

    @Test("A driver stores the holder's input while its process remains an independent turn")
    func storedOwnerInput() throws {
        let input = MeterDesk.StepInput.read(adjusted: true)
        let stored = try #require(MeterDesk.StepInput(formalValue: input.tlaValue))
        #expect(Set([input, stored, .read(adjusted: false)]).count == 2)

        let settings = MeterDriver.Configuration(offers: [input], tickets: [7],
            inbox: .init(capacity: 1), outbox: .init(capacity: 2))
        var machine = try _CheckedSubject<MeterDriver>(configuredWith: settings)
        try machine.step(.post(input: stored, ticket: 7))
        try machine.step(._inside_receiver(._inside_self(.tick)))
        try machine.step(._inside_self(.deliver))
        var delivered = try machine._systemModelForStep()
        #expect(delivered.receiver.cell.value == 1)
        #expect(delivered.inbox.pending.isEmpty)
        guard case .event(.measured) = try delivered.drain(),
              case .reply(ticket: 7, value: .read(2)) = try delivered.drain() else {
            Issue.record("Expected the receiver's event and the adjusted value after its tick")
            return
        }
        #expect(delivered.outbox.pending.isEmpty)
    }

    @Test("The imported holder includes nonpublic state in typed identity and formal projection")
    func boundPublicationIdentity() throws {
        func driver(_ count: Int) -> InventoryDriver {
            InventoryDriver(receiver: DeliveryInventory(initial: 4), inbox: .init(capacity: 2), outbox: .init(capacity: 3),
                offers: [], tickets: [], closed: false,
                publicationPlan: .retained(dropping: [DeliveryInventory._Outputs._case_notice.index], count: count))
        }
        let one = driver(1)
        let two = driver(2)
        #expect(one.structuralIdentity == driver(1).structuralIdentity)
        #expect(one.structuralIdentity != two.structuralIdentity)
        let token = try #require(TLAStateProjection.Token(validating: "publicationPlan"))
        for model in [one, two] {
            let fields = try _heldFormal(InventoryDriver.self, model)
            #expect(fields.value(for: token) == model.publicationPlan.tlaValue)
        }
    }

    @Test("The live executor retries a blocked FIFO head on the last drain and commits it once")
    func actorReleasesRoom() async throws {
        let start = try start(stock: 4, room: 3)
        let actor = try await InventoryDriver.Actor(machine: start, handler: nil)
        let first = _CheckedSubject<InventoryDriver>.Action.post(input: .take(amount: 2), ticket: nil)
        let second = _CheckedSubject<InventoryDriver>.Action.post(input: .take(amount: 1), ticket: 7)
        let drain = _CheckedSubject<InventoryDriver>.Action.drain

        // Compare with the ordinary machine after each input, including both failed admissions.
        var value = start
        for input in [first, second, drain, drain] {
            _ = try value.send(input)
            try await actor.send(input)
            try await actor.settle()
            let actual = try await actor.model
            let expected = try value._systemModelForStep()
            #expect(actual.structuralIdentity == expected.structuralIdentity)
        }
        var result = try await actor.model
        #expect(result.receiver.stock == 1)
        #expect(result.inbox.pending.isEmpty)
        try #require(result.outbox.pending.count == 3)
        guard case .event(.notice(1)) = try result.drain(),
              case .event(.notice(1)) = try result.drain(),
              case .reply(ticket: 7, value: .take(1)) = try result.drain() else {
            Issue.record("The second head owes two ordered events and one reply to the original ticket")
            return
        }
        #expect(result.outbox.pending.isEmpty)
    }

    @Test("Process publication can discard a payload case without discarding the other case")
    func selectedProcessOutput() throws {
        let driver = Driver<FilteredDesk>(
            receiver: FilteredDesk(), inbox: .init(capacity: 1), outbox: .init(capacity: 1),
            offers: [], tickets: [])
        let dropped: Set<Int> = [FilteredDesk._Outputs._case_issued.index]
        for number in [1, 2] {
            #expect(driver.publishing(.issued(number: number), dropping: dropped) == nil)
        }
        var published = try #require(driver.publishing(.notice, dropping: dropped))
        guard case .event(.notice) = try published.drain() else {
            Issue.record("Only notice belongs in this outbox")
            return
        }
        #expect(published.outbox.pending.isEmpty)
    }

    @Test("The driver reserves one retained event and one directed reply before taking the head")
    func retainedBatchWaitsForBothSlots() throws {
        var driver = Driver<FilteredDesk>(
            receiver: FilteredDesk(), inbox: .init(capacity: 2), outbox: .init(capacity: 2),
            offers: [], tickets: [], closed: false,
            publicationPlan: .retained(dropping: [FilteredDesk._Outputs._case_notice.index], count: 2))
        try driver.post(.take, ticket: 7)
        try driver.post(.take, ticket: 9)
        try driver._swiftTLAStep_deliver(_swiftTLAChoices: nil, _swiftTLAAssertions: nil)
        guard case .event(.issued(1)) = try driver.drain() else {
            Issue.record("Only the retained case can precede the reply")
            return
        }
        do {
            try driver._swiftTLAStep_deliver(_swiftTLAChoices: nil, _swiftTLAAssertions: nil)
            Issue.record("A single free slot cannot admit the second request")
        } catch {
            #expect(error.rejectedDemand == 2)
        }
        #expect(driver.receiver.next == 1)
        #expect(driver.inbox.pending.map(\.ticket) == [9])
        guard case .reply(ticket: 7, value: .take(1)) = try driver.drain() else {
            Issue.record("The first reply must remain at the head")
            return
        }
        try driver._swiftTLAStep_deliver(_swiftTLAChoices: nil, _swiftTLAAssertions: nil)
        guard case .event(.issued(2)) = try driver.drain(),
              case .reply(ticket: 9, value: .take(2)) = try driver.drain() else {
            Issue.record("The second request must publish once to its own ticket")
            return
        }
        #expect(driver.inbox.pending.isEmpty && driver.outbox.pending.isEmpty)
    }

    @Test func refusedHeadBlocksItsFollower() throws {
        var driver = try start(stock: 1, room: 3)._systemModelForStep()
        let delivery = try #require(driver._turnList.first { InventoryDriver._linkedName($0) == "deliver" })
        let empty = driver._take(delivery)
        #expect(!empty)
        try driver.post(.take(amount: 2), ticket: 7)
        try driver.post(.take(amount: 1), ticket: 9)
        let before = driver.structuralIdentity
        #expect(throws: Refusal(reason: "full")) { try driver.post(.take(amount: 0), ticket: nil) }
        for _ in 0..<2 {
            let accepted = driver._take(delivery)
            #expect(!accepted)
            #expect(driver.structuralIdentity == before)
            #expect(driver.receiver.stock == 1)
            #expect(driver.inbox.pending.map(\.ticket) == [7, 9])
            #expect(driver.outbox.pending.isEmpty)
        }
    }

    @Test("The driver distinguishes a failed reservation from a receiver guard")
    func refusedBeforeOrInsideReceiver() throws {
        for capacity in [2, 3] {
            var driver = try start(stock: 1, room: capacity)._systemModelForStep()
            try driver.post(.take(amount: 2), ticket: 7)
            let before = driver.structuralIdentity
            do {
                try driver._swiftTLAStep_deliver(_swiftTLAChoices: nil, _swiftTLAAssertions: nil)
                Issue.record("An overdrawn request cannot be serviced")
            } catch {
                if capacity == 2 {
                    #expect(error.rejectedDemand == 2)
                    #expect(error.description == "outbox full")
                } else {
                    #expect(error.rejectedDemand == nil)
                }
            }
            #expect(driver.structuralIdentity == before)
        }
        #expect(Refusal(reason: "outbox full").rejectedDemand == nil)
    }

    @Test(arguments: [0, 1, 2, 3, 4])
    func reservationIncludesEveryEventAndTheReply(_ room: Int) throws {
        var machine = try start(stock: 4, room: room)
        try machine.step(.post(input: .take(amount: 1), ticket: 9))
        let posted = try machine._systemModelForStep()
        #expect(posted.receiver.stock == 4)
        #expect(posted.inbox.pending.map(\.ticket) == [9])
        #expect(posted.outbox.pending.isEmpty)
        let turns = try machine.successors().filter { $0.action == ._inside_self(.deliver) }
        try #require(turns.count == (room >= 3 ? 1 : 0))
        var direct = posted
        let delivery = try #require(direct._turnList.first { InventoryDriver._linkedName($0) == "deliver" })
        let accepted = direct._take(delivery)
        #expect(accepted == (room >= 3))
        guard room >= 3 else {
            #expect(direct.structuralIdentity == posted.structuralIdentity)
            return
        }
        var delivered = try turns[0].machine._systemModelForStep()
        #expect(delivered.structuralIdentity == direct.structuralIdentity)
        #expect(delivered.receiver.stock == 3)
        #expect(delivered.inbox.pending.isEmpty)
        try #require(delivered.outbox.pending.count == 3)
        guard case .event(.notice(1)) = delivered.outbox.pending[0],
              case .event(.notice(3)) = delivered.outbox.pending[1],
              case .reply(ticket: 9, value: .take(3)) = delivered.outbox.pending[2] else {
            Issue.record("Expected both notices in order, then the reply addressed to ticket 9")
            return
        }

        // The second batch fits exactly behind ticket 9, but not behind both 9 and its last notice.
        let addressed = room == 4
        try delivered.post(.take(amount: 1), ticket: addressed ? 7 : nil)
        try delivered.post(.take(amount: 2), ticket: nil)
        _ = try delivered.drain()
        let before = delivered.structuralIdentity
        do {
            try delivered._swiftTLAStep_deliver(_swiftTLAChoices: nil, _swiftTLAAssertions: nil)
            Issue.record("One missing slot must block the whole batch")
        } catch {
            #expect(error.rejectedDemand == 2)
        }
        #expect(delivered.structuralIdentity == before)
        _ = try delivered.drain()
        try delivered._swiftTLAStep_deliver(_swiftTLAChoices: nil, _swiftTLAAssertions: nil)
        #expect(delivered.receiver.stock == 2)
        try #require(delivered.inbox.pending.count == 1)
        guard case .take(2) = delivered.inbox.pending[0].input,
              case .reply(ticket: 9, value: .take(3)) = try delivered.drain(),
              case .event(.notice(1)) = try delivered.drain(),
              case .event(.notice(2)) = try delivered.drain() else {
            Issue.record("The existing reply must precede both notices while the follower waits")
            return
        }
        if addressed {
            guard case .reply(ticket: 7, value: .take(2)) = try delivered.drain() else {
                Issue.record("The new reply must follow both notices")
                return
            }
        }
        #expect(delivered.outbox.pending.isEmpty)
    }

    @Test func drainThenRetryKeepsDuplicateEventsAndFIFOTickets() throws {
        var driver = try start(stock: 4, room: 3)._systemModelForStep()
        let delivery = try #require(driver._turnList.first { InventoryDriver._linkedName($0) == "deliver" })
        try driver.post(.take(amount: 2), ticket: nil)
        try driver.post(.take(amount: 1), ticket: 7)
        let first = driver._take(delivery)
        try #require(first)
        #expect(driver.receiver.stock == 2)
        #expect(driver.inbox.pending.map(\.ticket) == [7])
        try #require(driver.outbox.pending.count == 2)
        for _ in 0..<2 {
            let before = driver.structuralIdentity
            let blocked = driver._take(delivery)
            #expect(!blocked)
            #expect(driver.structuralIdentity == before)
            guard case .event(.notice(2)) = try driver.drain() else {
                Issue.record("Expected each occurrence of the one-way notice, without a reply")
                return
            }
        }
        let retried = driver._take(delivery)
        try #require(retried)
        #expect(driver.receiver.stock == 1)
        #expect(driver.inbox.pending.isEmpty)
        guard case .event(.notice(1)) = try driver.drain(),
              case .event(.notice(1)) = try driver.drain(),
              case .reply(ticket: 7, value: .take(1)) = try driver.drain() else {
            Issue.record("The retry must commit the same head and both sends before its reply")
            return
        }
        #expect(driver.outbox.pending.isEmpty)
        #expect(throws: Refusal(reason: "empty")) { try driver.drain() }
    }

    @Test func quietAlternativeDoesNotLowerTheRequestBound() throws {
        for capacity in [2, 3] {
            var driver = try start(stock: 1, room: capacity)._systemModelForStep()
            try driver.post(.take(amount: 0), ticket: 9)
            let delivery = try #require(driver._turnList.first { InventoryDriver._linkedName($0) == "deliver" })
            let before = driver.structuralIdentity
            let accepted = driver._take(delivery)
            #expect(accepted == (capacity == 3))
            if capacity == 2 {
                #expect(driver.structuralIdentity == before)
            } else {
                #expect(driver.inbox.pending.isEmpty)
                #expect(driver.receiver.stock == 1)
                try #require(driver.outbox.pending.count == 1)
                guard case .reply(ticket: 9, value: .take(1)) = try driver.drain() else {
                    Issue.record("A successful quiet call still owes the addressed reply")
                    return
                }
            }
        }
    }
}
