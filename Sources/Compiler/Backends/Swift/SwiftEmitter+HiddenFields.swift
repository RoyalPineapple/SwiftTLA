import SwiftTLA
import SwiftTLACheckedModel

extension SwiftEmitter {
    /// The fields the machine keeps beside the author's stored properties (`MacroCompilation.hiddenFields`).
    var hiddenFields: [HiddenField] { model.hiddenFields }

    /// The machine keeps outputs (`MacroCompilation.hasOutputs`).
    var hasOutputs: Bool { model.hasOutputs }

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
}
