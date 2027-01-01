import SwiftTLA
import SwiftTLACheckedModel

/// A value the machine keeps beside the author's stored properties.
enum HiddenField: Hashable {
    /// Where a process stands, a value it keeps between its turns, or whether it waits: a checked field
    /// (`SwiftEmitter.processFields`).
    case process(FieldID)
    /// The outputs the last step asked for, which the state keeps until they are delivered.
    case outputs
    /// A procedure's frame stack or one of its argument slots. The lowered program lays these out; the checked plan
    /// follows each call itself (`Plan.frames(at:)`), so they go with the lowered program.
    case procedure(VariableID)
}

extension SwiftEmitter {
    /// The fields the machine keeps beside the author's stored properties, in the checked model's order: for each process,
    /// where it stands (unless its plan never needs it), the values it keeps and whether it waits; then the outputs; then
    /// any procedure frames.
    var hiddenFields: [HiddenField] {
        var fields: [HiddenField] = []
        for process in authoredProcesses {
            guard let plan = process.plan else { continue }
            if !plan.canOmitPosition { fields.append(.process(process.position)) }
            fields += plan.locals.map { .process($0.field) }
            if let waiting = plan.waiting { fields.append(.process(waiting)) }
        }
        if hasOutputs { fields.append(.outputs) }
        fields += program.layout.variables.filter(isProcedureSlot).map { .procedure($0.id) }
        return fields
    }

    /// The model says what it asks of the world (`@Outputs`), or the gate keeps a field for the outputs.
    var hasOutputs: Bool { model.effectsType != nil || checked.fields.contains { $0.storage == .effects } }

    /// The name the machine gives the outputs it keeps.
    static let outputs = "_outputs"

    /// The name of hidden field `field` in the machine.
    func slot(of field: HiddenField) -> String {
        switch field {
        case .process(let id): variable(id)
        case .outputs: Self.outputs
        case .procedure(let id): slotName(id)
        }
    }

    /// The Swift type of hidden field `field`: what a process keeps as the author's struct stores it
    /// (`processFieldType`), the outputs as the library observes them, or a procedure slot's lowered type.
    func type(of field: HiddenField) throws -> String {
        switch field {
        case .process(let id):
            guard let type = try processFieldType(id) else { throw unsupported("a process field without a Swift type") }
            return type
        case .outputs: return "[SwiftTLA.TransitionEffectObservation]"
        case .procedure(let id):
            guard let type = program.variableTypes[id] else { throw unsupported("a procedure slot without a type") }
            return try swiftType(type)
        }
    }

    /// Hidden field `field` of the state `prefix` names, as generated code computes with it (`stateValue(_:prefix:)`).
    func value(of field: HiddenField, prefix: String) throws -> String {
        switch field {
        case .process(let id): try stateValue(id, prefix: prefix)
        case .outputs: prefix + Self.outputs
        case .procedure(let id): try stateValue(of: id, prefix: prefix)
        }
    }

    /// The start of hidden field `field`, for each member of a process family read on `loaded`: where the process enters,
    /// what it keeps before its first turn, not waiting, no outputs, or an empty procedure frame.
    func start(of field: HiddenField, loaded: String) throws -> String {
        let start = switch field {
        case .process(let id): try processFieldStart(id, loaded: loaded)
        case .outputs: "[]"
        case .procedure(let id): try procedureStart(id, loaded: loaded)
        }
        guard let start else { throw unsupported("a hidden field with a start that no process plan gives") }
        return start
    }

    /// Where the author's struct `value` stores hidden field `field`, when it stores it: the outputs it holds (or, with
    /// `arriving`, the outputs it arrives with), where a process stands, or a value the process keeps. `nil` when only
    /// the machine keeps it.
    func heldControl(_ field: HiddenField, on value: String, arriving: Bool = false) -> String? {
        if field == .outputs {
            guard model.effectsType != nil else { return "[SwiftTLA.TransitionEffectObservation]()" }
            return arriving ? "\(value)._swiftTLAArriving ?? []" : "SwiftTLA._heldOutputs(\(value)._swiftTLAOutputs)"
        }
        if case .process(let id) = field, case .position(let ordinal)? = processFields[id] {
            return storedPositions(of: ordinal, on: value)
        }
        return keptFields()?.first(where: { $0.field == field }).map { "\(value).\(localPath)\($0.property)" }
    }

    /// `heldControl(_:on:arriving:)` for the lowered variable `variable`, for the code that still walks the lowered
    /// layout. It goes with the lowered program.
    func heldControl(_ variable: CompiledVariableLayout, on value: String, arriving: Bool = false) -> String? {
        hiddenField(of: variable).flatMap { heldControl($0, on: value, arriving: arriving) }
    }

    /// The hidden field the lowered variable `variable` lays out, for the code that still walks the lowered layout; `nil`
    /// for one of the author's stored properties. It goes with the lowered program.
    func hiddenField(of variable: CompiledVariableLayout) -> HiddenField? {
        if variable.declaration.name == TransitionEffectCall.root { return .outputs }
        if isProcedureSlot(variable) { return .procedure(variable.id) }
        guard let field = model.field(of: variable.id), processFields[field] != nil else { return nil }
        return .process(field)
    }

    /// A procedure's frame stack, or one of its numbered argument slots.
    private func isProcedureSlot(_ variable: CompiledVariableLayout) -> Bool {
        switch variable.declaration.origin {
        case .procedureStack: true
        case .compiler: authoredProcesses.contains { $0.procedureSlots?[variable.declaration.name] != nil }
        default: false
        }
    }
}
