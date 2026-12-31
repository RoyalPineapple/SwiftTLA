import SwiftTLA
import SwiftTLAMacros

/// One pool belongs to one physical reply endpoint. Aliases share that pool.
/// A ticket is an opaque name in this pool, independent of the application key.
@TLAModel
public struct LeasePool {
    /// Resolve a checked role path and copy at admission. Two simultaneous
    /// calls by one copy still have their own process and suspension site.
    public struct Caller: Hashable, Sendable {
        public let path: [Int]
        public let key: Int
        public let lifetime: Int
        public let process: Int
        public let site: Int
    }

    /// Construct a caller before the pool has acquired any tickets.
    public static func caller(path: [Int], key: Int, lifetime: Int, process: Int, site: Int) -> Caller {
        Caller(path: path, key: key, lifetime: lifetime, process: process, site: site)
    }

    /// The physical return route. Capture it before handing the input to a child.
    public struct Address: Hashable, Sendable {
        public let endpoint: Int
        public let ticket: Int
    }

    public struct Call: Hashable, Sendable {
        public let address: Address
        public let caller: Caller
    }

    public enum Disposition: String, CaseIterable, Hashable, Sendable {
        case resume, retire, invalid
    }

    enum CallerReview: String, CaseIterable, Sendable {
        case refuse, inspect, preserve
    }

    enum ReceiverReview: String, CaseIterable, Sendable {
        case keep, revoke, replace, invalid
    }

    /// Removing a dictionary entry revokes its one-way traffic, including
    /// sends earlier in that turn. A later entry at the same key starts empty.
    /// Directed work must instead drain after close, even for retired callers.
    static func receiverReview(copy: Bool, present: Bool, reset: Bool, directed: Bool) -> ReceiverReview {
        present && !reset ? ReceiverReview.keep
            : (!copy || directed ? ReceiverReview.invalid : (present ? ReceiverReview.replace : ReceiverReview.revoke))
    }

    /// A new request must come from a live process and have a ticket domain.
    static func requestReview(retired: Bool, capacity: Int) -> CallerReview {
        retired || capacity <= 0 ? .refuse : .inspect
    }

    /// A projected retired ticket still has to drain, even when its
    /// replacement already owns the same process binding.
    func projectionReview(_ ticket: Int) -> CallerReview {
        retired.contains(ticket) ? .preserve : .inspect
    }

    public let endpoint: Int
    public let tickets: [Int]
    public let callers: [Caller]
    public private(set) var closed = false
    public private(set) var pending: [Int: Caller] = [:]
    public private(set) var retired: Set<Int> = []

    public init(endpoint: Int, tickets: [Int], callers: [Caller]) {
        self.endpoint = endpoint
        self.tickets = tickets
        self.callers = callers
    }

    /// Once the receiver closes, even an empty inbox does not justify reuse.
    /// The terminal consume releases the final reference, including saved work.
    public var reusable: Bool { closed && pending.keys.count == 0 }

    public func available(_ ticket: Int) -> Bool {
        tickets.contains(ticket) && !pending.keys.contains(ticket)
    }

    /// Select in the declared order. Retired calls still occupy their
    /// tickets until the final receipt is consumed.
    func firstAvailable() -> Int? {
        let free = tickets.filter { ticket in !pending.keys.contains(ticket) }
        return free.first
    }

    /// The caller can own a pending ticket after leaving the live roster.
    func liveCaller(_ ticket: Int) -> Caller? {
        retired.contains(ticket) ? nil : pending[ticket]
    }

    /// Reserve alongside the real post. Moving the head to a service, saving
    /// a result, or forwarding the call never returns its ticket to this pool.
    @Action public mutating func reserve(
        @In(\Self.tickets) _ ticket: Int, @In(\Self.callers) for caller: Caller
    ) throws(Refusal) -> Call {
        try #when(!closed, "receiver closed")
        try #when(available(ticket), "ticket unavailable")
        try #when(!pending.keys.contains { key in pending[key]! == caller }, "already waiting")
        pending.updateValue(caller, forKey: ticket)
        return Call(address: Address(endpoint: endpoint, ticket: ticket), caller: caller)
    }

    /// Removing a caller retires all its sites and processes. The original
    /// ticket remains unavailable even if a replacement has the same key.
    @Action public mutating func retire(@In(\Self.callers) _ caller: Caller) {
        let removed = pending.keys.filter { ticket in
            pending[ticket]!.path == caller.path && pending[ticket]!.key == caller.key
                && pending[ticket]!.lifetime == caller.lifetime
        }
        retired = retired.union(Set(removed))
    }

    @Action public mutating func close() {
        closed = true
    }

    /// The physical receipt must match the captured endpoint, occurrence and
    /// caller. No instruction looks up a replacement by application key.
    public func route(_ call: Call) -> Disposition {
        let ticket = call.address.ticket
        let matches = call.address.endpoint == endpoint && pending.keys.contains(ticket) && pending[ticket]! == call.caller
        return !matches ? Disposition.invalid : (retired.contains(ticket) ? Disposition.retire : Disposition.resume)
    }

    public var outstanding: [Call] {
        tickets.filter { ticket in pending.keys.contains(ticket) }.map { ticket in
            Call(address: Address(endpoint: endpoint, ticket: ticket), caller: pending[ticket]!)
        }
    }

    public var endpoints: [Int] { [endpoint] }

    @Action public mutating func consume(
        @In(\Self.endpoints) endpoint: Int, @In(\Self.tickets) ticket: Int, @In(\Self.callers) caller: Caller
    ) throws(Refusal) -> Disposition {
        let result = route(Call(address: Address(endpoint: endpoint, ticket: ticket), caller: caller))
        try #when(result != Disposition.invalid, "unissued reply")
        pending.removeValue(forKey: ticket)
        retired.remove(ticket)
        return result
    }

    @Invariant var accounted: Bool {
        retired.allSatisfy { ticket in pending.keys.contains(ticket) }
            && pending.keys.allSatisfy { ticket in tickets.contains(ticket) }
    }
}
