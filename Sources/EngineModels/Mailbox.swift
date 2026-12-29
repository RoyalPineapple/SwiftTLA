import SwiftTLA
import SwiftTLAMacros

/// A FIFO whose owner reserves space for the whole turn before it publishes.
/// A failed admission leaves the head available for the next turn.
@TLAModel
public struct Mailbox<Element: Sendable> {
    public let capacity: Int
    public private(set) var pending: [Element] = []

    public init(capacity: Int) {
        self.capacity = capacity
    }

    /// Count all writes to this destination, including any addressed reply.
    /// A removal planned for later in the turn supplies no space here.
    public func hasRoom(for count: Int) -> Bool {
        count >= 0 && pending.count <= capacity && count <= capacity - pending.count
    }

    /// Replies or other in-flight publications already holding slots compete
    /// with this turn even when the queue is empty.
    public func admits(_ count: Int, reserving slots: Int) -> Bool {
        slots >= 0 && hasRoom(for: slots) && count >= 0 && count <= capacity - pending.count - slots
    }

    @Action public mutating func current() throws(Refusal) -> Element {
        try #when(!pending.isEmpty, "empty")
        return pending[0]
    }

    /// Publication after admission is total. A bad bound is a model fault.
    @Action public mutating func append(_ element: Element) {
        assert(hasRoom(for: 1))
        pending.append(element)
    }

    @Action public mutating func removeFirst() {
        pending = Array(pending.dropFirst())
    }

    @Invariant var bounded: Bool { pending.count <= capacity }
}
