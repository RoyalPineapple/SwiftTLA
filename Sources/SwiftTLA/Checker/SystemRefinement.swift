extension SystemSpecification where Configuration == EmptyModelConfiguration {
    public static func _refinementConfiguration(of _: Model) -> Configuration { .init() }
}

extension SystemClaim {
    /// An authored mapping supplies the target's settings and public state. Each held machine also
    /// keeps its own control and nested queues. Deliveries belong to wires, independently of the
    /// order the two models declare their members.
    public static func refinement<Target: SystemSpecification>(
        _ property: Spec.Property, name: String, swiftName: String, target: SystemMachine<Target>.Type,
        behavior: ModelBehavior, roles: [String: String], mapping: @escaping @Sendable (Spec.Model) throws -> Target.Model
    ) -> Self {
        Self(property: property, name: name, kind: .refinement(swiftName: swiftName) { source, visitor in
            let configuration = try Target._refinementConfiguration(of: mapping(source._systemModel()))
            var bounds: [String: Int] = [:]
            for (role, _) in target._systemCopyRoles {
                bounds[role] = source.copyBounds[roles[role] ?? role]
            }
            let initial = try target.initialMachines(configuration: configuration, copies: bounds)
            guard let start = initial.first else { throw ExplorationError.noInitialStates }
            let layout = try SystemRefinementLayout<Spec, Target>(roles: roles)
            try visitor.visit(property, initialMachines: initial, abstractBehavior: behavior) { snapshot in
                let model = try mapping(SystemMachine<Spec>.model(at: snapshot))
                guard Target._refinementConfiguration(of: model) == configuration else {
                    throw ExplorationError.configurationMismatch
                }
                return try layout.project(model, from: snapshot, into: start)
            }
        })
    }
}

/// The mapping supplies the target owner. Every member carries its continuation
/// and nested queues across the role map.
private struct SystemRefinementLayout<Source: SystemSpecification, Target: SystemSpecification> {
    let members: [Int]
    let wires: [Int]

    init(roles: [String: String]) throws {
        members = try Target.members.map { member in
            guard let role = roles[member.role] else { throw SystemMachineError.memberMismatch }
            guard let index = Source.members.firstIndex(where: { $0.role == role && $0.isLinked == member.isLinked }) else {
                throw SystemMachineError.memberMismatch
            }
            let from = Source.members[index]
            guard from.isCopies == member.isCopies,
                !member.isCopies || from.copyRoles.first?.model == member.copyRoles.first?.model else {
                throw SystemMachineError.memberMismatch
            }
            return index
        }
        wires = try Target.wires.map { wire in
            let sender = wire.senderRole(in: Target.members)
            let receiver = wire.receiverRole(in: Target.members)
            guard let index = Source.wires.firstIndex(where: {
                $0.senderRole(in: Source.members) == (roles[sender] ?? sender)
                    && $0.receiverRole(in: Source.members) == (roles[receiver] ?? receiver)
            }) else { throw SystemMachineError.memberMismatch }
            return index
        }
    }

    func project(_ model: Target.Model, from source: SystemSnapshot, into start: SystemMachine<Target>) throws -> SystemMachine<Target> {
        let sourceBoxes = source.members
        var boxes = start.snapshot.members
        for (index, member) in members.enumerated() {
            let carried = sourceBoxes[member]
            // A dictionary contains only unconfigured machines. Match its model type
            // in the layout, where that information is available even for an empty dictionary.
            if let machine = carried.base, let target = boxes[index].base {
                try checkConfiguration(machine, against: target)
            } else if carried.base != nil || boxes[index].base != nil {
                throw SystemMachineError.memberMismatch
            }
            boxes[index] = carried
        }
        // A mapped owned child already carries its continuation in the authored
        // value. Use the same storage and ID pools as the abstract initial states.
        if start.snapshot.owned != nil { return try start._systemStored(model) }
        let owner = NetworkOwner(model)
        let target = SystemModels(members: boxes, configuration: start.snapshot.configuration, owner: owner)
        let stored = try Target.store(model, into: target)
        // Each declared queue can have zero or more live copies. A copy's id survives
        // changes to the order in which the source and target list their members.
        let actual = SystemMachine<Source>.wires(for: sourceBoxes)
        let physical = Source.queues(sourceBoxes)
        var leases = LinkedLeases()
        let queues = try SystemMachine<Target>.wires(for: stored).map { wire in
            guard let slot = actual.firstIndex(where: {
                $0.declaration == wires[wire.declaration] && $0.copyNumber == wire.copyNumber
            }) else { throw SystemMachineError.memberMismatch }
            if wire.carried != nil {
                let receiver = Target.members[wire.linkedMember].role
                try leases.carry(from: source.leases, endpoint: actual[slot].endpoint, to: wire.endpoint) { address in
                    var hops = address.hops
                    if let first = hops.first {
                        guard let role = members.firstIndex(where: { Source.members[$0].role == first.role }) else {
                            throw SystemMachineError.memberMismatch
                        }
                        hops[0] = .init(role: Target.members[role].role, requirement: first.requirement, copy: first.copy)
                    }
                    let service = hops.isEmpty ? receiver : address.service
                    guard let path = SystemMachine<Target>.recipient(hops[...], service: service, from: receiver) else {
                        throw SystemMachineError.memberMismatch
                    }
                    return (.init(hops: hops, family: address.family, process: address.process, site: address.site,
                                  service: service, operation: address.operation, retired: address.retired), path)
                }
            }
            return physical[slot].resized(to: wire.capacity)
        }
        let installed = try Target.updatedOwner(owner, stored, start.snapshot.configuration, queues: queues)
        return SystemMachine<Target>(members: stored,
            configuration: start.snapshot.configuration, owner: installed, leases: leases)
    }

    private func checkConfiguration<Member: SystemMemberMachine>(_ member: Member, against target: any SystemMemberMachine) throws {
        guard let target = target as? Member else { throw SystemMachineError.memberMismatch }
        guard member.hasSameConfiguration(as: target) else { throw ExplorationError.configurationMismatch }
    }
}
