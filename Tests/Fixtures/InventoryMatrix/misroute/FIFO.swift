import SwiftTLA
import SwiftTLAMacros

@TLAModel
public struct FIFO<Element: Sendable> {
    public let capacity: Int
    public private(set) var pending: [Element] = []

    public init(capacity: Int) {
        self.capacity = capacity
    }

    public func hasRoom(for count: Int) -> Bool {
        count >= 0 && pending.count + count <= capacity
    }

    @Action public mutating func current() throws(Refusal) -> Element {
        try #when(!pending.isEmpty, "empty")
        return pending[0]
    }

    // Only the pre-admitted batch uses these operations.
    @Action public mutating func append(_ element: Element) {
        assert(hasRoom(for: 1))
        pending.append(element)
    }

    @Action public mutating func removeFirst() {
        pending = Array(pending.dropFirst())
    }

    @Invariant var bounded: Bool { pending.count <= capacity }
}

@TLAModel
public struct Courier<M: Model> {
    public struct Request: Sendable {
        public let ticket: Int?
        public let input: M.Input
    }

    public enum Publication: Sendable {
        case event(M.Output)
        case reply(ticket: Int, value: M.Reply)
    }

    @Owned public private(set) var receiver: M
    @Owned public private(set) var inbox: FIFO<Request>
    @Owned public private(set) var outbox: FIFO<Publication>

    public let offers: [M.Input]
    public let tickets: [Int?]

    @Action public mutating func post(
        @In(\Self.offers) _ input: M.Input, @In(\Self.tickets) ticket: Int?
    ) throws(Refusal) {
        try #when(ticket != 0, "ticket zero is reserved for owner events")
        try #when(inbox.hasRoom(for: 1), "full")
        inbox.append(Request(ticket: ticket, input: input))
    }

    @Process private static func delivery() async throws {
        while true { try await deliver() }
    }

    @Step private mutating func deliver() throws(Refusal) {
        let request = try inbox.current()
        let ordinary = M.plan(of: request.input).toHolder
        let needed = ordinary + (request.ticket == nil ? 0 : 1)
        try #when(outbox.hasRoom(for: needed), "outbox full")
        let reply = try receiver.step(request.input)
        inbox.removeFirst()
        if let ticket = request.ticket {
            outbox.append(.reply(ticket: ticket + 1, value: reply))
        }
    }

    @Outputs(of: \Self.receiver)
    private mutating func publish(_ event: M.Output) {
        outbox.append(.event(event))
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
