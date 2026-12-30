extension LinkedReturnAddress {
    var caller: String { path.isEmpty ? "self" : path.joined(separator: ".") }
}

extension SystemSnapshot {
    /// Resolve the exact chain of bindings even if a retired caller is no longer present.
    static func recipient(_ hops: ArraySlice<LinkedReturnAddress.Hop>, service: String, from role: String) -> [Int]? {
        // A terminal service belongs to this holder. Only real forwarding
        // roles occupy member slots, including when a copy has since retired.
        guard let hop = hops.first else { return service == role ? [] : nil }
        guard let binding = Spec._bindings.first(where: {
            $0.target == role && $0.requirement == hop.requirement && Spec.members[$0.box].role == hop.role
        }), Spec.members[binding.box].isCopies == (hop.copy != nil),
              let provider = Spec.members[binding.box].provider,
              let rest = provider.recipient(hops.dropFirst(), service: service, from: hop.requirement) else { return nil }
        return [binding.box] + rest
    }

    /// Apply the resolved route as one delivery, without a queue at any forwarding role.
    static func returnStep(_ message: any Sendable, to address: LinkedReturnAddress, through boxes: ArraySlice<Int>,
                           models: SystemModels) throws -> SystemBoxStep {
        guard let hop = address.hops.first else {
            guard boxes.isEmpty else { throw ModelCompositionError.invalidReturnPath(address) }
            var model = try models._root(as: Spec.Model.self)
            try Spec._receive(message, address: address, on: &model)
            var step = SystemBoxStep(members: [], requests: [])
            step.owner = NetworkOwner(model)
            return step
        }
        guard let index = boxes.first, models.members.indices.contains(index) else {
            throw ModelCompositionError.invalidReturnPath(address)
        }
        var rest = address
        rest.hops.removeFirst()
        let member = models.members[index]
        let changed: SystemMemberState
        if hop.copy == nil, let base = member.base as? any LinkedProvider {
            changed = try SystemMemberState(base.returning(message, to: rest, through: boxes.dropFirst()))
        } else {
            guard let copy = member.copies.firstIndex(where: { $0.number == hop.copy }),
                  let child = member.copies[copy].machine as? any LinkedProvider else {
                throw ModelCompositionError.invalidReturnPath(address)
            }
            let next = try child.returning(message, to: rest, through: boxes.dropFirst())
            changed = member.replacing(copy, with: next, requests: []).member
        }
        return .init(members: [.init(box: index, member: changed)], requests: [])
    }

    func returning(_ message: any Sendable, to address: LinkedReturnAddress,
                   through boxes: ArraySlice<Int>) throws -> any SystemMemberMachine {
        let models = snapshot.installed
        let step = try Self.returnStep(message, to: address, through: boxes, models: models)
        var members = models.members
        for change in step.members { members[change.box] = change.member }
        if let owner = step.owner {
            return Self(members: members, configuration: snapshot.settings, owner: owner, leases: snapshot.leases)
        }
        return try restoring(snapshot.owner, members: members, from: models.members)
    }
}

extension SystemSpecification {
    /// A removed copy may have no inbox, or its wires may already have disappeared.
    /// Its declaration still names every service to which it could have sent a call.
    static func retireCopy(_ reset: TransitionEffectObservation, routes: SystemRoutes<Self>,
                           states: inout [SystemMemberState], leases: inout LinkedLeases,
                           outputs: inout [TransitionEffectObservation]) throws {
        guard let number = reset.copyNumber, case .member(let box, _) = reset.destination,
              members.indices.contains(box), members[box].isLinked else {
            throw ModelCompositionError.unresolvedLink(reset.destination?.name ?? reset.baseName)
        }
        let wire = routes.receiver(for: box, copy: number)
        let retained = leases.hasOutstanding(at: SystemWire<Self>.endpoint(for: box, copy: number))
        switch LeasePool.receiverReview(copy: members[box].isCopies, present: wire != nil, reset: true, directed: retained) {
        case .replace:
            guard let wire else {
                throw ModelCompositionError.invalidWire(role: members[box].role, copy: number, problem: .missingInbox)
            }
            try states[box].updateDriver(for: number, role: members[box].role) { subject, _ in
                try wire.start(subject, with: routes.wires)
            }
        case .revoke: break
        case .keep, .invalid: throw ModelCompositionError.invalidWire(role: members[box].role, copy: number, problem: .invalidRetirement)
        }
        retireCaller(box: box, number: number, leases: &leases, outputs: &outputs)
    }

    /// The gate forbids replacing a live owned id in one turn. Compare the
    /// ordered id columns at commit, including removals by synchronous handlers.
    /// Linked dictionaries instead report explicit resets, even on reinsertion.
    static func retireOwnedCopies(from before: [SystemMemberState], to after: [SystemMemberState],
                                  leases: inout LinkedLeases, outputs: inout [TransitionEffectObservation]) {
        guard !_bindings.isEmpty else { return }
        let members = Self.members
        for box in before.indices where members[box].isCopies && !members[box].isLinked {
            let next = after[box].copies
            var kept = 0
            for old in before[box].copies {
                while kept < next.count && next[kept].number < old.number { kept += 1 }
                if kept == next.count || next[kept].number != old.number {
                    retireCaller(box: box, number: old.number, leases: &leases, outputs: &outputs)
                }
            }
        }
    }

    private static func retireCaller(box: Int, number: Int, leases: inout LinkedLeases,
                                     outputs: inout [TransitionEffectObservation]) {
        for binding in _bindings where binding.box == box {
            let path = [LinkedReturnAddress.Hop(role: members[box].role, requirement: binding.requirement, copy: number)]
            if case .requirement = binding.destination {
                var forwarded = TransitionEffectObservation(number, named: LinkedDoorSend.effectName(binding.target), fields: [])
                forwarded.destination = binding.destination
                forwarded.retirement = path
                outputs.append(forwarded)
            } else {
                leases.retire(path)
            }
        }
    }
}

extension SystemSnapshot {
    /// Carry each installed driver's FIFO and the matching return endpoint together.
    /// A target may reorder or rename roles and change the declared capacities.
    func project<Source: SystemSpecification>(
        _ model: Spec.Model, from source: SystemSnapshot<Source>, in _: Source.Type,
        roles: [Int], sourceMembers: [SystemMemberState]
    ) throws -> Self {
        let owner = NetworkOwner(model)
        let target = SystemModels(members: roles.map { sourceMembers[$0] }, configuration: snapshot.settings, owner: owner)
        let stored = try Spec.store(model, into: target)
        var leases = LinkedLeases()
        let queues = try Self.wires(for: stored).map { wire in
            let box = wire.linkedMember
            guard let driver = sourceMembers[roles[box]].driver(for: wire.copyNumber) else {
                throw ModelCompositionError.invalidWire(role: Spec.members[box].role, copy: wire.copyNumber, problem: .missingDriver)
            }
            let pair = driver.queues
            guard let queue = wire.carried == nil ? pair.outbox : pair.inbox else {
                throw ModelCompositionError.unknownWire(member: roles[box], output: wire.carried == nil)
            }
            if wire.carried != nil {
                let receiver = Spec.members[box].role
                guard let endpoint = SystemWire<Source>.endpoint(for: roles[box], copy: wire.copyNumber) else {
                    throw ModelCompositionError.invalidWire(role: receiver, copy: wire.copyNumber, problem: .invalidEndpoint)
                }
                try leases.carry(from: source.leases, endpoint: endpoint, to: wire.endpoint) { address in
                    var hops = address.hops
                    if let first = hops.first {
                        guard let role = roles.firstIndex(where: { Source.members[$0].role == first.role }) else {
                            throw ModelCompositionError.invalidReturnPath(address)
                        }
                        hops[0] = .init(role: Spec.members[role].role, requirement: first.requirement, copy: first.copy)
                    }
                    let service = hops.isEmpty ? receiver : address.service
                    guard let path = Self.recipient(hops[...], service: service, from: receiver) else {
                        throw ModelCompositionError.invalidReturnPath(address)
                    }
                    return (.init(hops: hops, family: address.family, process: address.process, site: address.site,
                                  service: service, operation: address.operation, retired: address.retired), path)
                }
            }
            return queue.resized(to: wire.capacity)
        }
        let installed = try Spec.updatedOwner(owner, stored, snapshot.settings, queues: queues)
        return Self(members: stored, configuration: snapshot.settings, owner: installed, leases: leases)
    }
}
