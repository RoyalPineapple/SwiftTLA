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
        Self(property: property, name: name, kind: .refinement(swiftName: swiftName) { source, graph in
            let configuration = try Target._refinementConfiguration(of: mapping(source._systemModel()))
            let initial = try target.initialMachines(configuration: configuration)
            guard let start = initial.first else { throw ExplorationError.noInitialStates }
            let layout = try SystemRefinementLayout<Spec, Target>(roles: roles)
            return try graph._checkRefinement(property, initialMachines: initial, abstractBehavior: behavior) { snapshot in
                let concrete = SystemMachine<Spec>(members: snapshot.members, queues: snapshot.queues,
                    configuration: snapshot.configuration)
                let model = try mapping(concrete._systemModel())
                guard Target._refinementConfiguration(of: model) == configuration else {
                    throw ExplorationError.configurationMismatch
                }
                return try layout.project(model, from: snapshot, into: start)
            }
        })
    }
}

/// A system's own box stores the state supplied by the mapping. Each other box travels
/// with its matching member, including state that cannot be read from its Swift struct.
private struct SystemRefinementLayout<Source: SystemSpecification, Target: SystemSpecification> {
    let members: [Int?]
    let wires: [Int]

    init(roles: [String: String]) throws {
        members = try Target.members.map { member in
            guard member.role != "self" else { return nil }
            let role = roles[member.role] ?? member.role
            guard let index = Source.members.firstIndex(where: { $0.role == role && $0.isLinked == member.isLinked }) else {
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
        var boxes = start.snapshot.members
        for (index, member) in members.enumerated() {
            if let member {
                let carried = source.members[member]
                try checkConfiguration(carried.base, against: boxes[index].base)
                boxes[index] = carried
            }
        }
        let target = SystemModels(members: boxes, configuration: start.snapshot.configuration)
        return SystemMachine<Target>(members: try Target.store(model, into: target), queues: wires.map { source.queues[$0] },
            configuration: start.snapshot.configuration)
    }

    private func checkConfiguration<Member: SystemMemberMachine>(_ member: Member, against target: any SystemMemberMachine) throws {
        guard let target = target as? Member else { throw SystemMachineError.memberMismatch }
        guard member.hasSameConfiguration(as: target) else { throw ExplorationError.configurationMismatch }
    }
}
