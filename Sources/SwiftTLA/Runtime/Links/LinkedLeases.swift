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

    private var pools: [Int: LeasePool] = [:]
    private var waiting: [Wait: LeasePool.Call] = [:]
    private var origins: [LeasePool.Address: LinkedReturnAddress] = [:]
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
        if pools[endpoint] == nil {
            pools[endpoint] = LeasePool(endpoint: endpoint, tickets: Array(1...capacity), callers: [])
        }
        guard let ticket = pools[endpoint]?.tickets.first(where: { pools[endpoint]?.available($0) == true }) else {
            throw SystemMachineError.exceededQueueBound
        }
        // A ticket interns this concrete process/family binding for the
        // duration of its lease. It cannot be reused by a replacement.
        let caller = LeasePool.caller(path: boxes, key: address.copy ?? 0, lifetime: ticket, process: ticket, site: address.site)
        guard let call = try pools[endpoint]?.reserve(ticket, for: caller) else { throw SystemMachineError.memberMismatch }
        waiting[key] = call
        origins[call.address] = address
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
            guard let call = waiting[key], let address = origins[call.address] else { continue }
            pools[call.address.endpoint]?.retire(call.caller)
            release(key, at: address)
        }
    }

    func check(_ message: TransitionEffectObservation, on endpoint: Int) throws {
        guard let call = message.lease, let address = message.address,
              endpoint == call.address.endpoint, var origin = origins[call.address] else {
            throw SystemMachineError.memberMismatch
        }
        let status = disposition(call)
        origin.retired = status == .retire && address.retired
        guard status != .invalid, origin == address else { throw SystemMachineError.memberMismatch }
    }

    /// Reports and formal identity expose the original route marked retired.
    /// No mailbox is rewritten by a removal or inspected to admit a call.
    func project(_ queues: [Mailbox<TransitionEffectObservation>]) -> [Mailbox<TransitionEffectObservation>] {
        guard pools.values.contains(where: { !$0.retired.isEmpty }) else { return queues }
        return queues.map { queue in
            var pending = queue.pending
            for index in pending.indices {
                if let call = pending[index].lease, disposition(call) == .retire {
                    pending[index].address?.retired = true
                }
            }
            return Mailbox(capacity: queue.capacity, pending: pending)
        }
    }

    func disposition(_ call: LeasePool.Call) -> LeasePool.Disposition {
        pools[call.address.endpoint]?.route(call) ?? .invalid
    }

    mutating func consume(_ call: LeasePool.Call, at address: LinkedReturnAddress) throws {
        let endpoint = call.address.endpoint
        let key = Wait(address)
        let result = disposition(call)
        guard result != .invalid, result == .retire || waiting[key] == call,
              let consumed = try pools[endpoint]?.consume(endpoint: endpoint, ticket: call.address.ticket, caller: call.caller)
        else { throw SystemMachineError.memberMismatch }
        origins.removeValue(forKey: call.address)
        if consumed == .resume { release(key, at: address) }
        if pools[endpoint]?.pending.isEmpty == true { pools.removeValue(forKey: endpoint) }
    }
}
