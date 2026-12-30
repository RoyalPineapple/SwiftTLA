extension SystemSnapshot {
    /// No candidate enumeration: an unrelated input domain could be the operation that trapped.
    public func _recordedAction(_ call: FormalActionCall) throws -> Action? {
        guard Spec._ownerRecord == nil,
              Self._systemCopyRoles.allSatisfy({ snapshot.settings.pools.sizes[$0.model] != nil }) else { return nil }
        var result = try Spec._recordedOwnerAction(call, pools: snapshot.settings.pools)
        let parts = snapshot.members
        let members = Spec.members
        for (index, member) in members.enumerated() {
            guard let action = try member.recordedAction(parts[index], call) else { continue }
            guard result == nil else { return nil }
            result = action
        }
        if Spec._hasLinkedMembers {
            for wire in Self.wires(for: parts) where Self.deliveryCall(wire, in: members) == call {
                guard result == nil else { return nil }
                result = wire.delivery
            }
        }
        return result
    }

    /// The model's input `action` as a message through a `@Linked` door names it: its public name and its values.
    public static func _systemFormalCall(for action: Action) throws -> FormalActionCall {
        if let own = Spec._ownAction(action) {
            let call = try Spec._ownerCall(own)
            guard let name = Spec._ownerInputs[call.name] else { throw LinkedDoorError.cannotSend(String(describing: Spec.Model.self)) }
            return FormalActionCall(name: name, arguments: call.arguments)
        }
        if let (call, _) = try Spec._inputCall(action) { return call }
        throw LinkedDoorError.cannotSend(String(describing: Spec.Model.self))
    }

    /// The names of the arguments of the input `action`, as its member names them.
    public static func _systemFormalLabels(for action: Action) -> [String] {
        if let own = Spec._ownAction(action) { return Spec._ownerLabels(own) }
        return (try? Spec._inputCall(action)?.1) ?? []
    }

    public func formalCall(for action: Action) throws -> FormalActionCall {
        try Self.formalCall(for: action) {
            let parts = snapshot.members
            return (parts, snapshot.owned == nil ? Self.wires(for: parts) : [])
        }
    }

    private static func deliveryCall(_ wire: SystemWire<Spec>, in members: [SystemMember<Spec>]) -> FormalActionCall {
        let sender = wire.carried == nil ? members[wire.linkedMember].role : "self"
        return FormalActionCall(name: SystemFormalNames.deliveryStepName(from: sender, effect: wire.effect),
                                arguments: wire.copyValue.map { [$0] } ?? [])
    }

    /// Calls on the owner need no member projection. For a member or delivery,
    /// use the roster that existed before this particular occurrence.
    static func formalCall(for action: Action, at source: () -> ([SystemMemberState], [SystemWire<Spec>])) throws -> FormalActionCall {
        if let call = Spec._boundCall(action) { return call }
        if let own = Spec._ownAction(action) {
            let call = try Spec._ownerCall(own)
            return FormalActionCall(name: Spec._ownerInputs[call.name] ?? call.name, arguments: call.arguments)
        }
        let (parts, wires) = source()
        let members = Spec.members
        for wire in wires where action == wire.delivery { return deliveryCall(wire, in: members) }
        for (index, member) in members.enumerated() {
            if let call = try member.formalCall(parts[index], action) { return call }
        }
        throw GeneratedMachineError.noMatchingSuccessor(reason: "No part of the model takes \(action)")
    }

    /// Reuse the checked field tokens and declared queue names without constructing any members.
    @_documentation(visibility: internal)
    public static var _formalFieldNames: [String] {
        let own = Spec._ownerFieldNames
        if Spec._ownerRecord != nil { return own }
        let members = Spec.members
        var names = own.map { SystemFormalNames.variableName(role: "self", field: $0) }
        for member in members {
            names += member.machineType._formalFieldNames.map { SystemFormalNames.variableName(role: member.role, field: $0) }
        }
        names += Spec.wires.map { $0.queueField(in: members) }
        return names
    }

    /// Each box's fields under its role, and each queue as `_queue_role_effect`.
    public func formalProjection(of snapshot: SystemSnapshot) throws -> TLAStateProjection {
        try snapshot.projection(layout: .flat)
    }

    private static func ownerRecord(at snapshot: SystemSnapshot) throws -> TLARecord? {
        guard let project = Spec._ownerRecord else { return nil }
        let model = try snapshot._systemModelForStep()
        guard case .record(let record) = try project(model) else {
            throw ModelCompositionError.invalidProjection(model: Spec.name, field: "owner record")
        }
        return record
    }

    func projection(layout: SystemProjection) throws -> TLAStateProjection {
        try Self.project(snapshot, layout: layout, parts: Self.reportParts(snapshot))
    }

    typealias ReportParts = (states: [SystemMemberState], wires: [SystemWire<Spec>], queues: [Mailbox<TransitionEffectObservation>])

    static func reportParts(_ snapshot: SystemSnapshot?) -> ReportParts {
        guard let snapshot else { return ([], [], []) }
        let states = snapshot.members
        return (states, snapshot.owned == nil ? Self.wires(for: states) : [], snapshot.queues(for: states))
    }

    static func project(_ snapshot: SystemSnapshot, layout: SystemProjection,
                        parts: @autoclosure () -> ReportParts) throws -> TLAStateProjection {
        if let record = try Self.ownerRecord(at: snapshot) {
            return try TLAStateProjection(validating: record.fields.map { try layout.entry($0.name, value: $0.value) })
        }
        let members = Spec.members
        let model = try snapshot._systemModelForStep()
        let own = try Spec._ownerProjection(model, exported: layout != .flat)
        var entries: [TLAStateProjection.Entry]
        switch layout {
        case .embedded:
            let position = Spec._ownerPosition
            let value = _LinkedFormal.record(own, position: position?.field, locals: Spec._ownerLocals)
            guard case .record(let record) = try embeddedPosition(value, position) else {
                throw ModelCompositionError.invalidProjection(model: Spec.name, field: "embedded record")
            }
            entries = try record.fields.map { try layout.entry($0.name, value: $0.value) }
        case .flat:
            entries = try own.entries.map {
                let name = SystemFormalNames.variableName(role: "self", field: $0.token.description)
                return try layout.entry(name, value: $0.value)
            }
        case .exported:
            entries = own.entries
        }
        let (states, bound, queues) = parts()
        for (index, member) in members.enumerated() {
            entries += try member.projection(states[index], layout)
        }
        guard queues.count == bound.count else {
            throw ModelCompositionError.wireCount(expected: bound.count, actual: queues.count)
        }
        // Binding expands each declaration into consecutive physical queues.
        // Consume them once, including zero queues for an empty copy family.
        var next = 0
        for (position, wire) in Spec.wires.enumerated() {
            let name = wire.queueField(in: members)
            guard let token = TLAStateProjection.Token(validating: name) else {
                throw TLAStateProjectionDiagnostic.invalidKey(path: name)
            }
            var copies: [TLAValue: TLAValue] = [:]
            var value = TLAValue.tuple([])
            while next < bound.count, bound[next].declaration == position {
                let messages = TLAValue.tuple(try queues[next].pending.map { try $0.formalValue })
                if let id = bound[next].copyValue { copies[id] = messages } else { value = messages }
                next += 1
            }
            entries.append(.init(token: token, value: wire.bind == nil ? value : .function(copies)))
        }
        return try TLAStateProjection(validating: entries)
    }

    public func describeForReport(_ snapshot: SystemSnapshot) throws -> String {
        try Self.describe(snapshot, prefix: "").joined(separator: " · ")
    }

    /// A bound holder's record includes its position and payload-only roles that have no member machine.
    private static func ownerFields(at snapshot: SystemSnapshot) throws -> [(name: String, value: String)]? {
        guard let record = try ownerRecord(at: snapshot) else { return nil }
        var result: [(name: String, value: String)] = []
        func visit(_ record: TLARecord, prefix: String) {
            for field in record.fields {
                let name = prefix + field.name
                if case .record(let child) = field.value, !child.fields.isEmpty {
                    visit(child, prefix: name + ".")
                } else {
                    result.append((name, field.value.description))
                }
            }
        }
        visit(record, prefix: "")
        return result
    }

    /// Each box's fields under its role (`phone.state`), then the messages waiting on each wire, oldest first
    /// (`phone.pairRequest waiting`), as an empty list when none waits.
    public func describeFieldsForReport(_ snapshot: SystemSnapshot) throws -> [(name: String, value: String)] {
        if let fields = try Self.ownerFields(at: snapshot) { return fields }
        let members = Spec.members
        var fields = try Spec._ownerFields(snapshot._systemModelForStep()).map {
            (name: "self." + $0.name, value: $0.value)
        }
        let states = snapshot.members
        fields += try members.indices.flatMap { try members[$0].fields(states[$0]) }
        let queues = snapshot.queues
        for (position, wire) in Self.wires(for: states).enumerated() {
            let name = wire.path(in: members) + (wire.carried == nil ? ".outputs" : ".inputs")
            let waiting = try queues[position].pending.map { try wire.message($0, in: members).text }
            fields.append((name: name + " waiting", value: "[" + waiting.joined(separator: ", ") + "]"))
        }
        return fields
    }

    /// Each box's state and each waiting queue, under its path from the top model: `prefix` is the path of this
    /// system, with its dot.
    static func describe(_ snapshot: SystemSnapshot, prefix: String) throws -> [String] {
        if let fields = try ownerFields(at: snapshot) {
            return fields.map { "\(prefix)\($0.name): \($0.value)" }
        }
        let members = Spec.members
        var parts: [String] = []
        let fields = try Spec._ownerFields(snapshot._systemModelForStep())
        if !fields.isEmpty {
            parts.append(prefix + "self: " + fields.map { "\($0.name): \($0.value)" }.joined(separator: ", "))
        }
        let states = snapshot.members
        parts += try members.indices.flatMap { try members[$0].describe(states[$0], prefix) }
        let queues = snapshot.queues
        for (position, wire) in wires(for: states).enumerated() where !queues[position].pending.isEmpty {
            let messages = try queues[position].pending.map { try wire.message($0, in: members).text }
            parts.append(prefix + wire.path(in: members) + " waits: " + messages.joined(separator: ", "))
        }
        return parts
    }
}

/// A report names flattened fields. The exported TLA+ instead declares one record per role
/// and a function from copy IDs to records for a family.
enum SystemProjection {
    case flat, exported, embedded

    func entry(_ role: String, value: TLAValue) throws -> TLAStateProjection.Entry {
        guard let token = TLAStateProjection.Token(validating: role) else {
            throw TLAStateProjectionDiagnostic.invalidKey(path: role)
        }
        return .init(token: token, value: value)
    }
}

extension StateMachine {
    package func exportedProjection(of snapshot: Identity) throws -> TLAStateProjection {
        if Self.self is any ScheduledSystem.Type, let system = snapshot as? any ScheduledSystem {
            return try system.projection(layout: .exported)
        }
        return try formalProjection(of: snapshot)
    }
}

extension SystemMemberMachine {
    /// Keep a system's queues and nested records. Only the embedded own part
    /// uses the record spelling of a counter. Top-level projections keep the native layout.
    func exportedRecord() throws -> TLAValue {
        if let system = self as? any ScheduledSystem {
            return _LinkedFormal.record(try system.projection(layout: .embedded))
        }
        let position = Self._embeddedPosition
        let value = _LinkedFormal.record(try formalProjection(of: snapshot),
            position: position?.field, locals: Self._embeddedLocals)
        return try embeddedPosition(value, position)
    }
}

private func embeddedPosition(_ value: TLAValue, _ position: (field: String, constant: String?)?) throws -> TLAValue {
    guard let position, let label = position.constant else { return value }
    guard case .record(let record) = value, record.value(named: position.field) == nil else {
        throw ModelCompositionError.invalidPosition(field: position.field, expected: label)
    }
    return .record(record.replacing(.string(label), for: position.field))
}
