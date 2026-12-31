/// The wire's ordinal names one physical return endpoint. Every alias of
/// that binding reserves in the same pool. Ticket numbers are opaque local
/// names, so they do not participate in the projected queue identity.
struct LinkedLeases: Sendable {
    private typealias Endpoint = ReplyEndpoint<LinkedReturnAddress, LinkedReturnAddress>
    private typealias Completion = Continuations<LinkedReturnAddress>.Completion
    private var endpoints: [Int: Endpoint] = [:]

    private typealias Projection = (calls: LeasePool, requests: [Int: LinkedReturnAddress], ready: [Completion])

    /// Bind each ticket in its own pool. During projection the destination
    /// also includes the prefix already rebound but not yet published.
    private func checkWait(_ address: LinkedReturnAddress, review: LeasePool.CallerReview,
                           reservation: (endpoint: Int, capacity: Int)? = nil, carrying prefix: Projection? = nil) throws {
        switch review {
        case .refuse:
            if let reservation, !address.retired {
                throw ModelCompositionError.invalidLeaseCapacity(endpoint: reservation.endpoint, capacity: reservation.capacity)
            }
            throw ModelCompositionError.invalidCaller(address)
        case .preserve: return
        case .inspect: break
        }
        func inspect(_ pool: LeasePool, _ routes: [Int: LinkedReturnAddress], _ completions: [Completion]) throws {
            func check(_ ticket: Int, _ route: LinkedReturnAddress) throws {
                let samePath = address.hops.elementsEqual(route.hops) { $0.role == $1.role && $0.copy == $1.copy }
                guard AdmissionRules.permitsWait(live: pool.liveCaller(ticket) != nil, samePath: samePath,
                                                 sameProcess: address.process == route.process, sameFamily: address.family == route.family)
                else { throw ModelCompositionError.callerAlreadyWaiting(address) }
            }
            for (ticket, route) in routes { try check(ticket, route) }
            for item in completions { try check(item.request.address.ticket, item.value) }
        }
        for slot in endpoints.values { try inspect(slot.calls, slot.requests, slot.replies.ready) }
        if let prefix { try inspect(prefix.calls, prefix.requests, prefix.ready) }
    }

    /// The finite ticket domain covers both queues. The request keeps the
    /// same ticket while changing queues, including on the quiet reply path.
    mutating func reserve(_ address: LinkedReturnAddress, on endpoint: Int, through boxes: [Int],
                          capacity: Int) throws -> LeasePool.Call {
        try checkWait(address, review: LeasePool.requestReview(retired: address.retired, capacity: capacity),
                      reservation: (endpoint, capacity))
        if endpoints[endpoint] == nil {
            endpoints[endpoint] = ReplyEndpoint(
                calls: LeasePool(endpoint: endpoint, tickets: Array(1...capacity), callers: []),
                replies: Continuations(capacity: capacity))
        }
        guard let ticket = endpoints[endpoint]?.calls.firstAvailable() else {
            throw ModelCompositionError.exceededQueueBound
        }
        // A ticket interns this concrete process/family binding for the
        // duration of its lease. It cannot be reused by a replacement.
        let caller = LeasePool.caller(path: boxes, key: address.copy ?? 0, lifetime: ticket, process: ticket, site: address.site)
        guard let call = try endpoints[endpoint]?.reserve(ticket, for: caller, route: address) else {
            throw ModelCompositionError.invalidLease(endpoint: endpoint, ticket: ticket, problem: .unreserved)
        }
        return call
    }

    /// Rebind the endpoint together with its physical FIFO during refinement.
    /// No post, service turn, reply or continuation is executed by projection.
    mutating func carry(from source: Self, endpoint: Int, to target: Int,
                        rebind: (LinkedReturnAddress) throws -> (LinkedReturnAddress, [Int])) throws {
        guard let slot = source.endpoints[endpoint] else { return }
        guard endpoints[target] == nil else { throw ModelCompositionError.duplicateEndpoint(target) }
        var pending: [Int: LeasePool.Caller] = [:]
        var requests: [Int: LinkedReturnAddress] = [:]
        var ready: [Completion] = []
        func translated(_ address: LinkedReturnAddress, ticket: Int) throws -> LinkedReturnAddress {
            guard let prior = slot.calls.pending[ticket] else {
                throw ModelCompositionError.invalidLease(endpoint: endpoint, ticket: ticket, problem: .notPending)
            }
            let (next, boxes) = try rebind(address)
            let caller = LeasePool.caller(path: boxes, key: prior.key, lifetime: prior.lifetime, process: prior.process, site: prior.site)
            try checkWait(next, review: slot.calls.projectionReview(ticket), carrying: (slot.calls, requests, ready))
            pending[ticket] = caller
            return next
        }
        func call(_ original: LeasePool.Call) throws -> LeasePool.Call {
            let ticket = original.address.ticket
            guard original.address.endpoint == endpoint, let caller = pending[ticket] else {
                throw ModelCompositionError.invalidLease(endpoint: endpoint, ticket: ticket, problem: .wrongEndpoint)
            }
            return .init(address: .init(endpoint: target, ticket: ticket), caller: caller)
        }
        for (ticket, route) in slot.requests { requests[ticket] = try translated(route, ticket: ticket) }
        for item in slot.replies.ready {
            let value = try translated(item.value, ticket: item.request.address.ticket)
            ready.append(try .init(request: call(item.request), value: value))
        }
        let frames = try slot.replies.waiting.map { frame -> Continuations<LinkedReturnAddress>.Frame in
            try .init(upstream: call(frame.upstream), downstream: call(frame.downstream))
        }
        let calls = LeasePool(endpoint: target, tickets: slot.calls.tickets, callers: [],
                              closed: slot.calls.closed, pending: pending, retired: slot.calls.retired)
        endpoints[target] = ReplyEndpoint(calls: calls, replies: .init(capacity: slot.replies.capacity, waiting: frames, ready: ready),
                                          requests: requests)
    }

    /// A removal can target an ancestor of several suspended processes.
    /// Route it to the actual requests and completions, leaving both in place
    /// until their original ticket drains.
    mutating func retire(_ path: [LinkedReturnAddress.Hop]) {
        guard path.last?.copy != nil else { return }
        for (id, slot) in endpoints {
            func retire(_ ticket: Int, _ route: LinkedReturnAddress) {
                guard let caller = slot.calls.liveCaller(ticket), route.hops.starts(with: path, by: { actual, removed in
                    AdmissionRules.retiresCaller(sameRole: actual.role == removed.role && actual.requirement == removed.requirement,
                                                 sameCopy: actual.copy == removed.copy)
                }) else { return }
                endpoints[id]?.retire(caller)
            }
            for (ticket, route) in slot.requests { retire(ticket, route) }
            for item in slot.replies.ready { retire(item.request.address.ticket, item.value) }
        }
    }

    /// The pool still owns the request while an answer waits for delivery.
    func hasOutstanding(at endpoint: @autoclosure () -> Int?) -> Bool {
        guard !endpoints.isEmpty, let endpoint = endpoint() else { return false }
        return endpoints[endpoint]?.calls.pending.isEmpty == false
    }

    func completion(_ call: LeasePool.Call) -> LinkedReturnAddress? {
        endpoints[call.address.endpoint]?.replies.ready.first { $0.request == call }?.value
    }

    /// The caller can be removed between the service invocation and
    /// delivery. Transfer its saved route only when its answer is committed.
    mutating func complete(_ call: LeasePool.Call, at address: LinkedReturnAddress) throws {
        let endpoint = call.address.endpoint
        guard let request = endpoints[endpoint]?.requests[call.address.ticket] else {
            throw ModelCompositionError.invalidLease(endpoint: endpoint, ticket: call.address.ticket, problem: .noRequest)
        }
        guard request == address else {
            throw ModelCompositionError.invalidLease(endpoint: endpoint, ticket: call.address.ticket, problem: .wrongRoute)
        }
        do {
            try endpoints[endpoint]?.complete(call, value: address)
        } catch {
            throw ModelCompositionError.invalidLease(endpoint: endpoint, ticket: call.address.ticket, problem: .wrongCaller)
        }
    }

    /// Reports and formal identity expose the original route marked retired.
    /// No mailbox is rewritten by a removal or inspected to admit a call.
    func project(_ message: TransitionEffectObservation) -> TransitionEffectObservation {
        guard let call = message.lease, disposition(call) == .retire else { return message }
        var marked = message
        marked.address?.retired = true
        return marked
    }

    func call(at endpoint: Int, ticket: Int) throws -> LeasePool.Call {
        guard let caller = endpoints[endpoint]?.calls.pending[ticket] else {
            throw ModelCompositionError.invalidLease(endpoint: endpoint, ticket: ticket, problem: .notPending)
        }
        return .init(address: .init(endpoint: endpoint, ticket: ticket), caller: caller)
    }

    func request(at endpoint: Int, ticket: Int) throws -> (LeasePool.Call, LinkedReturnAddress) {
        guard let route = endpoints[endpoint]?.requests[ticket] else {
            throw ModelCompositionError.invalidLease(endpoint: endpoint, ticket: ticket, problem: .noRequest)
        }
        return (try call(at: endpoint, ticket: ticket), route)
    }

    func disposition(_ call: LeasePool.Call) -> LeasePool.Disposition {
        endpoints[call.address.endpoint]?.calls.route(call) ?? .invalid
    }

    mutating func consume(_ call: LeasePool.Call) throws -> ReplyEndpoint<LinkedReturnAddress, LinkedReturnAddress>.Receipt {
        let endpoint = call.address.endpoint
        guard let receipt = try? endpoints[endpoint]?.consume(call) else {
            throw ModelCompositionError.invalidLease(endpoint: endpoint, ticket: call.address.ticket, problem: .noMatchingCompletion)
        }
        if endpoints[endpoint]?.calls.pending.isEmpty == true { endpoints.removeValue(forKey: endpoint) }
        return receipt
    }
}
