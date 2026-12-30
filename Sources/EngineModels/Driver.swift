import SwiftTLA
import SwiftTLAMacros

/// Local delivery to an owned receiver. A nil ticket requests only the
/// receiver's events. A nonzero ticket addresses a reply after those events.
@TLAModel
public struct Driver<M: Model> {
    public struct Request: Sendable {
        public let ticket: Int?
        public let input: M.Input
    }

    public enum Publication: Sendable {
        case event(M.Output)
        case reply(ticket: Int, value: M.Reply)
    }

    /// The owning declaration supplies a retained batch only when its handler
    /// drops cases. The batch includes the addressed reply, if any.
    enum PublicationPlan: Hashable, Sendable {
        case all
        case retained(dropping: Set<String>, count: Int)
        case discard
    }

    @Owned public private(set) var receiver: M
    @Owned public private(set) var inbox: Mailbox<Request>
    @Owned public private(set) var outbox: Mailbox<Publication>

    public let offers: [M.Input]
    public let tickets: [Int?]
    public private(set) var closed = false
    private(set) var publicationPlan: PublicationPlan = .all

    /// A closed service admits no new work but continues servicing its
    /// accepted FIFO. The slot is free only after the final publication.
    @Action public mutating func close() throws(Refusal) {
        try #when(!closed, "receiver closed")
        closed = true
    }

    public var reusable: Bool {
        closed && inbox.pending.isEmpty && outbox.pending.isEmpty
    }

    @Action public mutating func post(
        @In(\Self.offers) _ input: M.Input, @In(\Self.tickets) ticket: Int?
    ) throws(Refusal) {
        try #when(!closed, "receiver closed")
        try #when(ticket != 0, "ticket zero is reserved for owner events")
        try #when(inbox.hasRoom(for: 1), "full")
        inbox.append(Request(ticket: ticket, input: input))
    }

    @Process private static func delivery() async throws {
        while true { try await deliver() }
    }

    @Step private mutating func deliver() throws(Refusal) {
        let request = try inbox.current()
        // Receiver events and the reply share the same physical destination.
        // Reserve their combined bound before the first write, even on a quiet branch.
        switch publicationPlan {
        case .all:
            let events = M.plan(of: request.input).toHolder
            let replySlots = request.ticket == nil ? 0 : 1
            guard outbox.admits(events, reserving: replySlots) else { throw .outboxFull(events) }
        case .retained(_, let count):
            guard outbox.hasRoom(for: count) else { throw .outboxFull(count) }
        case .discard:
            break
        }
        let reply = try receiver.step(request.input)
        inbox.removeFirst()
        if let ticket = request.ticket {
            if publicationPlan != .discard {
                outbox.append(.reply(ticket: ticket, value: reply))
            }
        }
    }

    @Outputs(of: \Self.receiver)
    private mutating func publish(_ event: M.Output) {
        switch publicationPlan {
        case .all:
            outbox.append(.event(event))
        case .retained(let dropped, _):
            if !dropped.contains(M._swiftTLAOutputName(event)) {
                outbox.append(.event(event))
            }
        case .discard:
            break
        }
    }

    @Action public mutating func drain() throws(Refusal) -> Publication {
        let oldest = try outbox.current()
        outbox.removeFirst()
        return oldest
    }

    @Invariant var bounded: Bool {
        inbox.pending.count <= inbox.capacity && outbox.pending.count <= outbox.capacity
    }
}
