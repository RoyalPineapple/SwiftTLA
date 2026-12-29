/// The wire's ordinal names one physical return endpoint. Every alias of
/// that binding reserves in the same pool. Ticket numbers are opaque local
/// names, so they do not participate in the projected queue identity.
struct LinkedLeases: Sendable {
    private typealias Endpoint = ReplyEndpoint<LinkedReturnAddress, LinkedReturnAddress>
    private typealias Completion = Continuations<LinkedReturnAddress>.Completion
    private var endpoints: [Int: Endpoint] = [:]

    /// A wait moves from the original request to the saved completion. Its
    /// identity belongs to the calling process, even across service aliases.
    private static func collides(_ address: LinkedReturnAddress, requests: [Int: LinkedReturnAddress],
                                 ready: [Completion], retired: Set<Int>) -> Bool {
        func matches(_ ticket: Int, _ other: LinkedReturnAddress) -> Bool {
            let sameCaller = address.hops.elementsEqual(other.hops) {
                $0.role == $1.role && $0.copy == $1.copy
            }
            return AdmissionRules.collides(retired: retired.contains(ticket), sameCaller: sameCaller,
                                           sameProcess: address.process == other.process, sameFamily: address.family == other.family)
        }
        return requests.contains { matches($0.key, $0.value) }
            || ready.contains { matches($0.request.address.ticket, $0.value) }
    }

    private func collides(_ address: LinkedReturnAddress) -> Bool {
        endpoints.values.contains {
            Self.collides(address, requests: $0.requests, ready: $0.replies.ready, retired: $0.calls.retired)
        }
    }

    /// The finite ticket domain covers both queues. The request keeps the
    /// same ticket while changing queues, including on the quiet reply path.
    mutating func reserve(_ address: LinkedReturnAddress, on endpoint: Int, through boxes: [Int],
                          capacity: Int) throws -> LeasePool.Call {
        guard !address.retired, !collides(address), capacity > 0 else { throw SystemMachineError.memberMismatch }
        if endpoints[endpoint] == nil {
            endpoints[endpoint] = ReplyEndpoint(
                calls: LeasePool(endpoint: endpoint, tickets: Array(1...capacity), callers: []),
                replies: Continuations(capacity: capacity))
        }
        guard let ticket = endpoints[endpoint]?.calls.tickets.first(where: { endpoints[endpoint]?.calls.available($0) == true }) else {
            throw SystemMachineError.exceededQueueBound
        }
        // A ticket interns this concrete process/family binding for the
        // duration of its lease. It cannot be reused by a replacement.
        let caller = LeasePool.caller(path: boxes, key: address.copy ?? 0, lifetime: ticket, process: ticket, site: address.site)
        guard let call = try endpoints[endpoint]?.reserve(ticket, for: caller, route: address) else {
            throw SystemMachineError.memberMismatch
        }
        return call
    }

    /// Rebind the endpoint together with its physical FIFO during refinement.
    /// No post, service turn, reply or continuation is executed by projection.
    mutating func carry(from source: Self, endpoint: Int, to target: Int,
                        rebind: (LinkedReturnAddress) throws -> (LinkedReturnAddress, [Int])) throws {
        guard let slot = source.endpoints[endpoint] else { return }
        guard endpoints[target] == nil else { throw SystemMachineError.memberMismatch }
        var pending: [Int: LeasePool.Caller] = [:]
        var requests: [Int: LinkedReturnAddress] = [:]
        var ready: [Completion] = []
        func translated(_ address: LinkedReturnAddress, ticket: Int) throws -> LinkedReturnAddress {
            guard let prior = slot.calls.pending[ticket] else { throw SystemMachineError.memberMismatch }
            let (next, boxes) = try rebind(address)
            let caller = LeasePool.caller(path: boxes, key: prior.key, lifetime: prior.lifetime, process: prior.process, site: prior.site)
            pending[ticket] = caller
            if !slot.calls.retired.contains(ticket),
               collides(next) || Self.collides(next, requests: requests, ready: ready, retired: slot.calls.retired) {
                throw SystemMachineError.memberMismatch
            }
            return next
        }
        func call(_ original: LeasePool.Call) throws -> LeasePool.Call {
            let ticket = original.address.ticket
            guard original.address.endpoint == endpoint, let caller = pending[ticket] else { throw SystemMachineError.memberMismatch }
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
                guard !slot.calls.retired.contains(ticket), route.hops.starts(with: path, by: { actual, removed in
                    AdmissionRules.retiresCaller(sameRole: actual.role == removed.role && actual.requirement == removed.requirement,
                                                 sameCopy: actual.copy == removed.copy)
                }), let caller = slot.calls.pending[ticket] else { return }
                endpoints[id]?.retire(caller)
            }
            for (ticket, route) in slot.requests { retire(ticket, route) }
            for item in slot.replies.ready { retire(item.request.address.ticket, item.value) }
        }
    }

    func completion(_ call: LeasePool.Call) -> LinkedReturnAddress? {
        endpoints[call.address.endpoint]?.replies.ready.first { $0.request == call }?.value
    }

    /// The caller can be removed between the service invocation and
    /// delivery. Transfer its saved route only when its answer is committed.
    mutating func complete(_ message: TransitionEffectObservation, on endpoint: Int) throws {
        guard let call = message.lease, endpoint == call.address.endpoint,
              let original = endpoints[endpoint]?.requests[call.address.ticket], original == message.address
        else { throw SystemMachineError.memberMismatch }
        do {
            try endpoints[endpoint]?.complete(call, value: original)
        } catch {
            throw SystemMachineError.memberMismatch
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

    func request(at endpoint: Int, ticket: Int) throws -> (LeasePool.Call, LinkedReturnAddress) {
        guard let slot = endpoints[endpoint], let caller = slot.calls.pending[ticket],
              let route = slot.requests[ticket] else { throw SystemMachineError.memberMismatch }
        return (.init(address: .init(endpoint: endpoint, ticket: ticket), caller: caller), route)
    }

    func answer(at endpoint: Int, ticket: Int) throws -> (LeasePool.Call, LinkedReturnAddress) {
        guard let caller = endpoints[endpoint]?.calls.pending[ticket] else { throw SystemMachineError.memberMismatch }
        let call = LeasePool.Call(address: .init(endpoint: endpoint, ticket: ticket), caller: caller)
        guard let address = completion(call) else { throw SystemMachineError.memberMismatch }
        return (call, address)
    }

    func disposition(_ call: LeasePool.Call) -> LeasePool.Disposition {
        endpoints[call.address.endpoint]?.calls.route(call) ?? .invalid
    }

    mutating func consume(_ call: LeasePool.Call, at address: LinkedReturnAddress) throws -> LeasePool.Disposition {
        let endpoint = call.address.endpoint
        guard completion(call) == address, let disposition = try endpoints[endpoint]?.consume(call)
        else { throw SystemMachineError.memberMismatch }
        if endpoints[endpoint]?.calls.pending.isEmpty == true { endpoints.removeValue(forKey: endpoint) }
        return disposition
    }
}
