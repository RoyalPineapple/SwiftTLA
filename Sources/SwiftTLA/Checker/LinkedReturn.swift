extension LinkedReturnAddress {
    var caller: String { path.isEmpty ? "self" : path.joined(separator: ".") }
}

extension SystemMachine {
    /// Walk back down the actual containment path. A forwarded reference has no
    /// queue, so updating its caller is part of this one return delivery.
    static func returnStep(_ message: TransitionEffectObservation, to address: LinkedReturnAddress, from role: String,
                           members: [SystemMemberState], configuration: SystemConfiguration) throws -> SystemBoxStep {
        guard let caller = address.path.first else {
            guard address.service == role, address.copy == nil else { throw SystemMachineError.memberMismatch }
            let models = SystemModels(members: members, configuration: configuration)
            var model = try Spec.load(models)
            try Spec._receive(message, address: address, on: &model)
            let stored = try Spec.store(model, into: models)
            return .init(members: stored.enumerated().map { .init(box: $0.offset, member: $0.element) }, requests: [])
        }
        guard let index = Spec.members.firstIndex(where: { $0.role == caller }),
              let link = Spec._bindings.first(where: { $0.box == index && $0.target == role }) else {
            throw SystemMachineError.memberMismatch
        }
        var rest = address
        rest.path.removeFirst()
        let member = members[index]
        let changed: SystemMemberState
        if let base = member.base as? any LinkedProvider {
            changed = try SystemMemberState(base.returning(message, to: rest, from: link.requirement))
        } else {
            guard let copy = member.copies.firstIndex(where: { $0.number == rest.copy }),
                  let child = member.copies[copy].machine as? any LinkedProvider else { throw SystemMachineError.memberMismatch }
            rest.copy = nil
            let next = try child.returning(message, to: rest, from: link.requirement)
            changed = member.replacing(copy, with: next, requests: []).member
        }
        return .init(members: [.init(box: index, member: changed)], requests: [])
    }

    func returning(_ message: TransitionEffectObservation, to address: LinkedReturnAddress, from role: String) throws -> any SystemMemberMachine {
        let step = try Self.returnStep(message, to: address, from: role, members: snapshot.members, configuration: snapshot.configuration)
        var members = snapshot.members
        for change in step.members { members[change.box] = change.member }
        return Self(members: members, queues: snapshot.queues, configuration: snapshot.configuration)
    }
}
