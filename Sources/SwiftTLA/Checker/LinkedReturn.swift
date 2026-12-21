extension LinkedReturnAddress {
    var caller: String { path.isEmpty ? "self" : path.joined(separator: ".") }
}

extension SystemMachine {
    /// Walk back down the actual containment path. A forwarded reference has no
    /// queue, so updating its caller is part of this one return delivery.
    static func returnStep(_ message: TransitionEffectObservation, to address: LinkedReturnAddress, from role: String,
                           members: [SystemMemberState], configuration: SystemConfiguration) throws -> SystemBoxStep {
        guard let hop = address.hops.first else {
            guard address.service == role, address.copy == nil else { throw SystemMachineError.memberMismatch }
            guard let box = Spec.members.firstIndex(where: { $0.role == "self" }),
                  let machine = members[box].base else { throw SystemMachineError.memberMismatch }
            let resumed = try machine._systemReceiving(message, address: address)
            return .init(members: [.init(box: box, member: SystemMemberState(resumed))], requests: [])
        }
        guard let index = Spec.members.firstIndex(where: { $0.role == hop.role }),
              Spec._bindings.contains(where: {
                  $0.box == index && $0.target == role && $0.requirement == hop.requirement
              }) else {
            throw SystemMachineError.memberMismatch
        }
        var rest = address
        rest.hops.removeFirst()
        let member = members[index]
        let changed: SystemMemberState
        if hop.copy == nil, let base = member.base as? any LinkedProvider {
            changed = try SystemMemberState(base.returning(message, to: rest, from: hop.requirement))
        } else {
            guard let copy = member.copies.firstIndex(where: { $0.number == hop.copy }),
                  let child = member.copies[copy].machine as? any LinkedProvider else { throw SystemMachineError.memberMismatch }
            let next = try child.returning(message, to: rest, from: hop.requirement)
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
