extension LinkedReturnAddress {
    var caller: String { path.isEmpty ? "self" : path.joined(separator: ".") }
}

extension SystemMachine {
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
    static func returnStep(_ message: TransitionEffectObservation, to address: LinkedReturnAddress, through boxes: ArraySlice<Int>,
                           models: SystemModels) throws -> SystemBoxStep {
        guard let hop = address.hops.first else {
            guard boxes.isEmpty else { throw SystemMachineError.memberMismatch }
            var model = try Spec.load(models)
            try Spec._receive(message, address: address, on: &model)
            var step = SystemBoxStep(members: [], requests: [])
            step.owner = NetworkOwner(model)
            return step
        }
        guard let index = boxes.first, models.members.indices.contains(index) else { throw SystemMachineError.memberMismatch }
        var rest = address
        rest.hops.removeFirst()
        let member = models.members[index]
        let changed: SystemMemberState
        if hop.copy == nil, let base = member.base as? any LinkedProvider {
            changed = try SystemMemberState(base.returning(message, to: rest, through: boxes.dropFirst()))
        } else {
            guard let copy = member.copies.firstIndex(where: { $0.number == hop.copy }),
                  let child = member.copies[copy].machine as? any LinkedProvider else { throw SystemMachineError.memberMismatch }
            let next = try child.returning(message, to: rest, through: boxes.dropFirst())
            changed = member.replacing(copy, with: next, requests: []).member
        }
        return .init(members: [.init(box: index, member: changed)], requests: [])
    }

    func returning(_ message: TransitionEffectObservation, to address: LinkedReturnAddress,
                   through boxes: ArraySlice<Int>) throws -> any SystemMemberMachine {
        let step = try Self.returnStep(message, to: address, through: boxes, models: snapshot.models)
        var members = snapshot.members
        for change in step.members { members[change.box] = change.member }
        return Self(members: members, queues: snapshot.queues, configuration: snapshot.configuration,
                    owner: try Spec.updatedOwner(step.owner ?? snapshot.owner, members, snapshot.configuration))
    }
}

extension SystemSpecification {
    /// A removed copy may have no inbox, or its wires may already have disappeared.
    /// Its declaration still names every service to which it could have sent a call.
    static func retireCopy(_ reset: TransitionEffectObservation, wires: [SystemWire<Self>],
                           queues: inout [Mailbox<TransitionEffectObservation>], outputs: inout [TransitionEffectObservation]) throws {
        guard let number = reset.copyNumber,
              let box = members.firstIndex(where: { $0.isCopies && reset.baseName == LinkedDoorSend.effectName($0.role) })
        else { throw SystemMachineError.memberMismatch }
        for index in wires.indices where wires[index].linkedMember == box && wires[index].copyNumber == number {
            queues[index] = Mailbox(capacity: wires[index].capacity)
        }
        for binding in _bindings where binding.box == box {
            let path = [LinkedReturnAddress.Hop(role: members[box].role, requirement: binding.requirement, copy: number)]
            if _requirements.contains(binding.target) {
                var forwarded = reset.renamed(LinkedDoorSend.effectName(binding.target))
                forwarded.copyNumber = nil
                forwarded.retirement = path
                outputs.append(forwarded)
            } else {
                retire(path, in: &queues)
            }
        }
    }

    /// Retire the entire removed subtree, including a request still awaiting service.
    static func retire(_ path: [LinkedReturnAddress.Hop], in queues: inout [Mailbox<TransitionEffectObservation>]) {
        guard let removed = path.last else { return }
        for position in queues.indices {
            var messages = queues[position].pending
            for slot in messages.indices {
                guard let hops = messages[slot].address?.hops, hops.count >= path.count else { continue }
                let candidate = hops[path.count - 1]
                if AdmissionRules.retiresCaller(
                    sameRole: hops.starts(with: path.dropLast()) && candidate.role == removed.role && candidate.requirement == removed.requirement,
                    sameCopy: candidate.copy == removed.copy) {
                    messages[slot].address?.retired = true
                }
            }
            queues[position] = Mailbox(capacity: queues[position].capacity, pending: messages)
        }
    }
}
