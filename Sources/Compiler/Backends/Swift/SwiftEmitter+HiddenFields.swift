import SwiftTLA
import SwiftTLACheckedModel

/// A value the machine keeps beside the author's stored properties.
enum HiddenField: Hashable {
    /// Where a process stands, a value it keeps between its turns, or whether it waits: a checked field
    /// (`SwiftEmitter.processFields`).
    case process(FieldID)
    /// The outputs the last step asked for, which the state keeps until they are delivered.
    case outputs
}

extension SwiftEmitter {
    /// The fields the machine keeps beside the author's stored properties, in the checked model's order: for each process,
    /// where it stands (unless its plan never needs it), the values it keeps and whether it waits; then the outputs. A
    /// procedure's saved frame is no field: the gate's plan inlines each call, so where the process stands says which call
    /// it is in, and the export keeps no frame either.
    var hiddenFields: [HiddenField] {
        var fields: [HiddenField] = []
        for process in authoredProcesses {
            guard let plan = process.plan else { continue }
            if !plan.canOmitPosition { fields.append(.process(process.position)) }
            fields += plan.locals.map { .process($0.field) }
            if let waiting = plan.waiting { fields.append(.process(waiting)) }
        }
        if hasOutputs { fields.append(.outputs) }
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
        }
    }

    /// The Swift type of hidden field `field`: what a process keeps as the author's struct stores it
    /// (`processFieldType`), or the outputs as the library observes them.
    func type(of field: HiddenField) throws -> String {
        switch field {
        case .process(let id):
            guard let type = try processFieldType(id) else { throw unsupported("a process field without a Swift type") }
            return type
        case .outputs: return "[SwiftTLA.TransitionEffectObservation]"
        }
    }

    /// Hidden field `field` of the state `prefix` names, as generated code computes with it (`stateValue(_:prefix:)`).
    func value(of field: HiddenField, prefix: String) throws -> String {
        switch field {
        case .process(let id): try stateValue(id, prefix: prefix)
        case .outputs: prefix + Self.outputs
        }
    }

    /// The start of hidden field `field`, for each member of a process family read on `loaded`: where the process enters,
    /// what it keeps before its first turn, not waiting, or no outputs.
    func start(of field: HiddenField, loaded: String) throws -> String {
        let start = switch field {
        case .process(let id): try processFieldStart(id, loaded: loaded)
        case .outputs: "[]"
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
        guard let field = model.field(of: variable.id), processFields[field] != nil else { return nil }
        return .process(field)
    }
}
