/// The wire's ordinal names one physical return endpoint. Every alias of
/// that binding reserves in the same pool. Ticket numbers are opaque local
/// names, so they do not participate in the projected queue identity.
struct LinkedLeases: Sendable {
    private struct Wait: Hashable, Sendable {
        let path: [String]
        let copies: [Int?]
        let process: String
        let family: TLAValue?

        init(_ address: LinkedReturnAddress) {
            path = address.path
            copies = address.hops.map(\.copy)
            process = address.process
            family = address.family
        }
    }

    private var endpoints: [Int: ReplyEndpoint<LinkedReturnAddress, LinkedReturnAddress>] = [:]
    private var waiting: [Wait: LeasePool.Call] = [:]
    private var descendants: [[LinkedReturnAddress.Hop]: Set<Wait>] = [:]

    private func paths(_ address: LinkedReturnAddress) -> [[LinkedReturnAddress.Hop]] {
        address.hops.indices.compactMap { index in
            address.hops[index].copy == nil ? nil : Array(address.hops[...index])
        }
    }

    /// The finite ticket domain covers both queues. The request keeps the
    /// same ticket while changing queues, including on the quiet reply path.
    mutating func reserve(_ address: LinkedReturnAddress, on endpoint: Int, through boxes: [Int],
                          capacity: Int) throws -> LeasePool.Call {
        let key = Wait(address)
        guard !address.retired, waiting[key] == nil, capacity > 0 else { throw SystemMachineError.memberMismatch }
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
        waiting[key] = call
        for path in paths(address) { descendants[path, default: []].insert(key) }
        return call
    }

    private mutating func release(_ key: Wait, at address: LinkedReturnAddress) {
        waiting.removeValue(forKey: key)
        for path in paths(address) {
            descendants[path]?.remove(key)
            if descendants[path]?.isEmpty == true { descendants.removeValue(forKey: path) }
        }
    }

    mutating func retire(_ path: [LinkedReturnAddress.Hop]) {
        guard let removed = descendants[path] else { return }
        for key in removed {
            guard let call = waiting[key], let address = request(call) ?? completion(call) else { continue }
            endpoints[call.address.endpoint]?.retire(call.caller)
            release(key, at: address)
        }
    }

    private func request(_ call: LeasePool.Call) -> LinkedReturnAddress? {
        endpoints[call.address.endpoint]?.requests[call.address.ticket]
    }

    func completion(_ call: LeasePool.Call) -> LinkedReturnAddress? {
        endpoints[call.address.endpoint]?.replies.ready.first { $0.request == call }?.value
    }

    /// The caller can be removed between the service invocation and
    /// delivery. Transfer its saved route only when its answer is committed.
    mutating func complete(_ message: TransitionEffectObservation, on endpoint: Int) throws {
        guard let call = message.lease, endpoint == call.address.endpoint,
              let original = request(call), original == message.address,
              disposition(call) != .invalid else { throw SystemMachineError.memberMismatch }
        try endpoints[endpoint]?.complete(call, value: original)
    }

    /// The call already identifies the exact owner and process selected
    /// at admission, even when that owner has since been replaced.
    func confirmedReply(_ call: LeasePool.Call, at address: LinkedReturnAddress, on endpoint: Int) throws -> LeasePool.Disposition {
        guard endpoint == call.address.endpoint, var origin = completion(call) else { throw SystemMachineError.memberMismatch }
        let status = disposition(call)
        origin.retired = status == .retire && address.retired
        guard status != .invalid, origin == address else { throw SystemMachineError.memberMismatch }
        return status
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

    mutating func consume(_ call: LeasePool.Call, at address: LinkedReturnAddress) throws {
        let endpoint = call.address.endpoint
        let key = Wait(address)
        let result = disposition(call)
        guard result != .invalid, result == .retire || waiting[key] == call,
              completion(call) == address, let consumed = try endpoints[endpoint]?.consume(call)
        else { throw SystemMachineError.memberMismatch }
        if consumed == .resume { release(key, at: address) }
        if endpoints[endpoint]?.calls.pending.isEmpty == true { endpoints.removeValue(forKey: endpoint) }
    }
}
