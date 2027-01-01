import SwiftTLA
import SwiftTLACheckedModel
import enum SwiftTLAGateCore.Gate

/// What a field the machine keeps beside the author's State holds for a process, read from the gate's process plan.
enum ProcessField {
    /// Where process `process` stands: the author's `Position`, or one for each member of a family.
    case position(process: Int)
    /// A value the process keeps between its turns.
    case kept(process: Int, local: SwiftTLACheckedModel.Model.Process.Plan.Local)
    /// Whether the process waits for a linked member's answer.
    case waiting(process: Int)

    var process: Int {
        switch self {
        case .position(let process), .kept(let process, _), .waiting(let process): process
        }
    }
}

extension SwiftEmitter {
    /// The lowered program still keys the machine's fields by `VariableID`: pair each field it keeps for a process with
    /// the process and its plan. One process has one counter; several each name theirs after their position field.
    static func processFields(
        program: IRProgram, processes: [SwiftTLACheckedModel.Model.Process]
    ) -> [VariableID: ProcessField] {
        var fields: [VariableID: ProcessField] = [:]
        let counters = program.layout.variables.filter { $0.declaration.origin == .programCounter }
        func named(_ name: String) -> VariableID? {
            program.layout.variables.first { $0.declaration.name == name }?.id
        }
        for (ordinal, process) in processes.enumerated() {
            let counter = processes.count > 1
                ? counters.first { $0.declaration.name == AlgorithmLowerer.counterName(ofProcess: process.formalName) }
                : counters.first
            if let counter { fields[counter.id] = .position(process: ordinal) }
            guard let plan = process.plan else { continue }
            for local in plan.locals {
                if let id = named(local.storageName) { fields[id] = .kept(process: ordinal, local: local) }
            }
            if let name = plan.waitingStorageName, let id = named(name) { fields[id] = .waiting(process: ordinal) }
        }
        return fields
    }

    /// The machine's name for a process field, from the plan: `_position`, `_kept_<local>` and `_waiting`, each ending
    /// with the process's suffix when the model has several processes.
    static func processFieldName(_ field: ProcessField, processes: [SwiftTLACheckedModel.Model.Process]) -> String {
        let suffix = Gate.NativeStorage.Position.suffix(of: processes[field.process].name.swift, several: processes.count > 1)
        switch field {
        case .position: return "_position" + suffix
        case .kept(_, let local): return "_kept" + suffix + "_" + Name.unescaped(local.name)
        case .waiting: return "_waiting" + suffix
        }
    }

    /// The author's `Position` enum of process `ordinal`.
    func positionType(of ordinal: Int) -> String {
        "\(model.surface.typeName).\(authoredProcesses[ordinal].positions.name)"
    }

    /// The case of process `ordinal`'s `Position` where its turn `index` waits; `nil`, or an index past its turns, is
    /// `.finished`.
    func position(_ index: Int?, of ordinal: Int) -> String {
        let cases = authoredProcesses[ordinal].positions.cases
        let name = index.flatMap { cases.indices.contains($0) ? cases[$0].name : nil } ?? "finished"
        return positionType(of: ordinal) + ".`" + Name.unescaped(name) + "`"
    }

    /// Where process `process` stands, when the machine keeps it.
    func counter(of process: Int) -> CompiledVariableLayout? {
        program.layout.variables.first { variable in
            guard case .position(let owner)? = processFields[variable.id] else { return false }
            return owner == process
        }
    }

    /// The Swift type of a field the machine keeps for a process, as the author's struct stores it: the author's
    /// `Position`, a kept value in the author's spelling (an empty or one-value sequence until the step that gives it, a
    /// loop counter itself), or the waiting flag; one for each member of a family. `nil` for any other field.
    func processFieldType(_ id: VariableID) throws -> String? {
        guard let field = processFields[id] else { return nil }
        let value: String
        switch field {
        case .position(let process): value = positionType(of: process)
        case .kept(_, let local):
            guard let spelled = local.swiftType else { return nil }
            value = local.start != nil ? spelled : "[\(spelled)]"
        case .waiting: value = nativeBoolType
        }
        guard authoredProcesses[field.process].family != nil else { return value }
        return "[\(try familyType(of: field.process)): \(value)]"
    }

    /// The member type of process family `ordinal`, as its function's parameter is written.
    func familyType(of ordinal: Int) throws -> String {
        guard let spelled = model.surface.authoredStruct?.processFamilyTypes[ordinal] else {
            throw unsupported("a process family without its member type")
        }
        return spelled
    }

    /// The closure that writes the formal value of a field the machine keeps for a process, from its plan: a position is
    /// the label of the author's `Position`, a loop counter an integer, a value from a step the sequence of at most one
    /// value, the waiting flag a Boolean; a family's field is a function of its member. `nil` for any other field.
    func processFieldWrite(_ id: VariableID) throws -> String? {
        guard let field = processFields[id] else { return nil }
        let one: String
        switch field {
        case .position: one = "{ position, out in try out.string(position.rawValue) }"
        case .kept(_, let local):
            if local.start != nil {
                one = formalWrite(.int)
            } else {
                // Until the step that gives it, the value is kept as a sequence of at most one value.
                guard case .optional(let wrapped) = local.type else { return nil }
                one = formalWrite(.array(wrapped))
            }
        case .waiting: one = formalWrite(.bool)
        }
        guard let family = authoredProcesses[field.process].family else { return one }
        return "{ value, out in \(memberFunction(of: family.type, "value", into: "out", value: one)) }"
    }

    /// Writes `entries`, a map from each member of a process family, as the export writes a function on `key`: a
    /// sequence or function on integers, a record on strings, otherwise a mapping.
    private func memberFunction(of key: ModelType, _ entries: String, into out: String, value: String) -> String {
        switch key {
        case .int: return "try \(out).integerFunction(\(entries), value: \(value))"
        case .string: return "try \(out).stringFunction(\(entries), key: { $0 }, value: \(value))"
        case .enumeration(let declared) where !declared.tagged && !declared.isUnion
            && declared.cases.allSatisfy({ $0.encoding == .string && $0.fields.isEmpty }):
            let cases = declared.cases.map { "case .`\(Name.unescaped($0.name))`: \(String(reflecting: $0.text))" }
            return """
            try \(out).stringFunction(\(entries), key: { member in
                switch member {
                \(cases.joined(separator: "\n"))
                }
            }, value: \(value))
            """
        default:
            return "try \(out).function(\(entries), key: { member, key in try key.projected(member.tlaValue) }, value: \(value))"
        }
    }

    /// The Swift type of a field the machine keeps beside the author's State.
    func hiddenFieldType(_ field: CompiledVariableLayout) throws -> String {
        if field.declaration.name == TransitionEffectCall.root { return "[SwiftTLA.TransitionEffectObservation]" }
        if let type = try processFieldType(field.id) { return type }
        guard let type = program.variableTypes[field.id] else { throw unsupported("a hidden field without a type") }
        return try swiftType(type)
    }

    /// The start of a field the machine keeps for one process outside a family, from the plan: where the process
    /// enters, a loop's lower bound, an empty sequence, or not waiting. `nil` for a family or any other field.
    /// A family's field starts at the same value for each member of the family, whose ids are the author's domain read
    /// on `loaded`.
    func processFieldStart(_ id: VariableID, loaded: String) throws -> String? {
        guard let field = processFields[id] else { return nil }
        let start: String
        switch field {
        case .position(let process): start = position(authoredProcesses[process].plan?.entry, of: process)
        case .kept(_, let local): start = local.start.map(String.init) ?? "[]"
        case .waiting: start = "false"
        }
        guard authoredProcesses[field.process].family != nil else { return start }
        return "SwiftTLA._familyStart(\(try familyMembers(of: field.process, loaded: loaded)), \(start))"
    }

    /// The start of a procedure's frame stack (empty) or of a procedure slot (its type's default value, which no
    /// frame has saved yet), for each member when the calling process is a family. `nil` for any other field.
    func procedureStart(_ id: VariableID, loaded: String) throws -> String? {
        let declaration = program.layout.variables[id.ordinal].declaration
        guard declaration.origin == .procedureStack || declaration.origin == .compiler,
              let stored = program.variableTypes[id] else { return nil }
        let family = authoredProcesses.indices.first { authoredProcesses[$0].family != nil }
        var type = stored
        if family != nil, case .dictionary(_, let element) = stored { type = element }
        let start = declaration.origin == .procedureStack ? "[]" : try procedureSlot(0, in: [], type: type, member: nil)
        guard let family else { return start }
        return "SwiftTLA._familyStart(\(try familyMembers(of: family, loaded: loaded)), \(start))"
    }

    /// The ids of the members of process family `process`: the author's domain read on `loaded`.
    private func familyMembers(of process: Int, loaded: String) throws -> String {
        guard let (action, _) = model.methods.first(where: { $0.value.turn?.process == process }),
              let binding = program[action].bindings.first else {
            throw unsupported("a process family without a turn that names its members")
        }
        return try authoredDomain(binding, of: program[action], loaded: loaded).values
    }

    /// A process location in an expression of the lowered program, as the case of the author's `Position` it names.
    /// The processes share one terminal location: with several, `.finished` takes its type from the other operand.
    func positionLiteral(_ id: ControlLocationID) throws -> String {
        guard let location = program.layout.controlLocations.first(where: { $0.id == id }) else {
            throw unsupported("a control location outside the layout")
        }
        if location.isTerminal {
            guard authoredProcesses.count == 1 else { return ".finished" }
            return position(nil, of: 0)
        }
        let turns = authoredProcesses.indices.flatMap { ordinal in
            authoredProcesses[ordinal].turns.indices.compactMap { index in
                authoredProcesses[ordinal].turns[index].action == location.renderedName ? (ordinal, index) : nil
            }
        }
        guard turns.count == 1, let (ordinal, index) = turns.first else {
            throw unsupported("a control location that is no single step of a process")
        }
        return position(index, of: ordinal)
    }

    /// A label read back into process `ordinal`'s `Position`, or a projection error.
    func positionDecoder(of ordinal: Int) -> String {
        positionDecoder(type: positionType(of: ordinal))
    }

    func positionDecoder(type: String) -> String {
        """
        { (_label: \(nativeStringType)) throws -> \(type) in
            guard let _position = \(type)(rawValue: _label) else {
                throw SwiftTLA.TLAStateProjectionDiagnostic.invalidValue(path: "position")
            }
            return _position
        }
        """
    }
}
