import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct NestedWorker {
    @Outputs enum Output: Hashable, Sendable { case audit }

    @Action mutating func increment(@In(7...8) _ amount: Int) -> Int {
        return amount + 1
    }
}

typealias NestedDriver = Driver<NestedWorker>

/// RefNested's two fixed requests have payloads 7 and 8. The only step
/// before its initial state seeds an empty mailbox through the public FIFO.
@TLAModel
struct NestedBroker {
    @Owned private(set) var inbox = DeliveryQueue(capacity: 2)
    @Owned private(set) var outbox = DeliveryQueue(capacity: 1)
    @Owned private(set) var worker = NestedDriver(receiver: NestedWorker(), inbox: .init(capacity: 1),
        outbox: .init(capacity: 1), offers: [.increment(amount: 7), .increment(amount: 8)], tickets: [11, 12])

    private(set) var loaded = false
    private(set) var pending = 0
    private(set) var value = 0
    private(set) var published = 0
    private(set) var tickets: [Int] = []
    private(set) var answers: [Int] = []

    @Process private static func requests() async throws {
        try await seed()
        while true { try await forward() }
    }

    @Step private mutating func seed() {
        inbox.append(1)
        inbox.append(2)
        loaded = true
    }

    @Step private mutating func forward() throws(Refusal) {
        try #when(pending == 0)
        let request = try inbox.current()
        try worker.post(.increment(amount: request + 6), ticket: request + 10)
        pending = request
        inbox.removeFirst()
    }

    @Process private static func responses() async throws {
        while true { try await receive() }
    }

    @Step private mutating func receive() throws(Refusal) {
        let response = try worker.drain()
        switch response {
        case .reply(let ticket, .increment(let answer)):
            assert(pending != 0 && pending + 10 == ticket)
            value = answer
        case .event: assert(false)
        }
    }

    @Process private static func continuations() async throws {
        while true { try await publish() }
    }

    @Step private mutating func publish() throws(Refusal) {
        try #when(value != 0 && outbox.hasRoom(for: 1))
        outbox.append(pending)
        published = value
        pending = 0
        value = 0
    }

    @Process private static func callers() async throws {
        while true { try await accept() }
    }

    @Step private mutating func accept() throws(Refusal) {
        let ticket = try outbox.current()
        tickets.append(ticket)
        answers.append(published)
        outbox.removeFirst()
        published = 0
    }

    @Invariant var validCall: Bool {
        tickets.count + inbox.pending.count + outbox.pending.count + (pending == 0 ? 0 : 1) == (loaded ? 2 : 0)
            && worker.inbox.pending.count + worker.outbox.pending.count + (value == 0 ? 0 : 1) == (pending == 0 ? 0 : 1)
            && tickets.count == answers.count
            && (tickets.isEmpty || (tickets[0] == 1 && answers[0] == 8))
            && (tickets.count < 2 || (tickets[1] == 2 && answers[1] == 9))
    }

    @Temporal var complete: TemporalProperty { .eventually(answers.count == 2) }
}
