extension LinkedReturnAddress {
    var caller: String { path.isEmpty ? "self" : path.joined(separator: ".") }
}

extension SystemMachine {
    /// Resolve the exact chain of bindings even if a retired caller is no longer present.
    static func recipient(_ hops: ArraySlice<LinkedReturnAddress.Hop>, service: String, from role: String) -> [Int]? {
        guard let hop = hops.first else {
            guard service == role, let box = Spec.members.firstIndex(where: { $0.role == "self" }) else { return nil }
            return [box]
        }
        guard let binding = Spec._bindings.first(where: {
            $0.target == role && $0.requirement == hop.requirement && Spec.members[$0.box].role == hop.role
        }), Spec.members[binding.box].isCopies == (hop.copy != nil),
              let provider = Spec.members[binding.box].provider,
              let rest = provider.recipient(hops.dropFirst(), service: service, from: hop.requirement) else { return nil }
        return [binding.box] + rest
    }

    /// Apply the resolved route as one delivery, without a queue at any forwarding role.
    static func returnStep(_ message: TransitionEffectObservation, to address: LinkedReturnAddress, through boxes: ArraySlice<Int>,
                           members: [SystemMemberState]) throws -> SystemBoxStep {
        guard let index = boxes.first else { throw SystemMachineError.memberMismatch }
        guard let hop = address.hops.first else {
            guard let machine = members[index].base else { throw SystemMachineError.memberMismatch }
            let resumed = try machine._systemReceiving(message, address: address)
            return .init(members: [.init(box: index, member: SystemMemberState(resumed))], requests: [])
        }
        var rest = address
        rest.hops.removeFirst()
        let member = members[index]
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
        let step = try Self.returnStep(message, to: address, through: boxes, members: snapshot.members)
        var members = snapshot.members
        for change in step.members { members[change.box] = change.member }
        return Self(members: members, queues: snapshot.queues, configuration: snapshot.configuration)
    }
}

extension SystemSpecification {
    /// A removed copy may have no inbox, or its wires may already have disappeared.
    /// Its declaration still names every service to which it could have sent a call.
    static func retireCopy(_ reset: TransitionEffectObservation, wires: [SystemWire<Self>],
                           queues: inout [[TransitionEffectObservation]], outputs: inout [TransitionEffectObservation]) throws {
        guard let number = reset.copyNumber,
              let box = members.firstIndex(where: { $0.isCopies && reset.baseName == LinkedDoorSend.effectName($0.role) })
        else { throw SystemMachineError.memberMismatch }
        for index in wires.indices where wires[index].linkedMember == box && wires[index].copyNumber == number {
            queues[index].removeAll()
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
    static func retire(_ path: [LinkedReturnAddress.Hop], in queues: inout [[TransitionEffectObservation]]) {
        guard let removed = path.last else { return }
        for position in queues.indices {
            for slot in queues[position].indices {
                guard let hops = queues[position][slot].address?.hops, hops.count >= path.count else { continue }
                let candidate = hops[path.count - 1]
                if SystemScheduling.retiresCaller(
                    sameRole: hops.starts(with: path.dropLast()) && candidate.role == removed.role && candidate.requirement == removed.requirement,
                    sameCopy: candidate.copy == removed.copy) {
                    queues[position][slot].address?.retired = true
                }
            }
        }
    }
}
