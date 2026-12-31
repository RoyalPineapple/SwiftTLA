import SwiftTLA
import SwiftTLAMacros

/// One physical destination keeps every request and its saved return route
/// until the caller consumes the reply, including replies to retired callers.
@TLAModel
struct ReplyEndpoint<Route: Sendable, Answer: Sendable> {
    @Owned private(set) var calls: LeasePool
    @Owned private(set) var replies: Continuations<Answer>
    private(set) var requests: [Int: Route] = [:]

    @Action mutating func reserve(_ ticket: Int, for caller: LeasePool.Caller, route: Route) throws(Refusal) -> LeasePool.Call {
        try save(ticket, for: caller, route: route)
    }

    /// A one-place service endpoint publishes a question exactly once.
    /// Reading a completion leaves it available until the turn commits.
    enum Poll: Sendable {
        case ask(LeasePool.Call)
        case waiting
        case answered(Continuations<Answer>.Completion)
    }

    @Action mutating func poll(_ route: Route) throws(Refusal) -> Poll {
        try #when(calls.tickets.count == 1 && calls.callers.count == 1, "expected one service site")
        if !replies.ready.isEmpty { return .answered(replies.ready[0]) }
        if !replies.waiting.isEmpty { return .waiting }
        let call = try save(calls.tickets[0], for: calls.callers[0], route: route)
        return .ask(call)
    }

    private mutating func save(_ ticket: Int, for caller: LeasePool.Caller, route: Route) throws(Refusal) -> LeasePool.Call {
        try #when(replies.waiting.count + replies.ready.count < replies.capacity, "no continuation slot")
        let call = try calls.reserve(ticket, for: caller)
        // Aliases forward the original request directly, without a second ticket.
        try replies.suspend(call, awaiting: call)
        requests.updateValue(route, forKey: ticket)
        return call
    }

    @Action mutating func retire(_ caller: LeasePool.Caller) {
        calls.retire(caller)
    }

    @Action mutating func close() {
        calls.close()
    }

    @Action mutating func complete(_ call: LeasePool.Call, value: Answer) throws(Refusal) {
        let ticket = call.address.ticket
        try #when(calls.route(call) != .invalid && requests.keys.contains(ticket), "not an outstanding call")
        replies.receive(call, value: value)
        requests.removeValue(forKey: ticket)
    }

    /// Deliver the saved answer and its lifetime decision together. A
    /// caller never selects or reconstructs the value from another queue.
    struct Receipt: Sendable {
        let value: Answer
        let disposition: LeasePool.Disposition
    }

    @Action mutating func consume(_ call: LeasePool.Call) throws(Refusal) -> Receipt {
        let completion = try replies.resume(call)
        let result = try calls.consume(endpoint: call.address.endpoint, ticket: call.address.ticket, caller: call.caller)
        return Receipt(value: completion.value, disposition: result)
    }

    @Invariant var accounted: Bool {
        requests.keys.count == replies.waiting.count
            && calls.pending.keys.count == replies.waiting.count + replies.ready.count
    }
}
