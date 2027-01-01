import SwiftTLACheckedModel

/// The facts the machine reads from the gate's checked model (`MacroCompilation.checked`) in place of the lowered
/// program's layout. Each read moves here as it leaves `IRProgram`; `NOTES-emitter-machine.md` maps the rest.
extension SwiftEmitter {
    var checked: SwiftTLACheckedModel.Model { model.checked }

    /// The model's settings in the order written: each instance `let` without a value, which the author's `init` sets.
    /// A member's settings that its holder constructs are the holder's constants, not settings. Only a role whose model
    /// is supplied (`Holder<Member>`) brings its member's settings into the holder's list (NOTES-emitter-machine.md).
    var checkedSettings: [SwiftTLACheckedModel.Model.Setting] { checked.settings }

    /// The machine is made with a `Configuration`: the model has settings.
    var hasSettings: Bool { !checkedSettings.isEmpty }

    /// The checked field of the author's stored property `name`.
    func checkedStateField(named name: String) throws -> SwiftTLACheckedModel.Model.Field {
        guard let field = checked.fields.first(where: { $0.storage == .state && $0.name.unescapedSwift == name }) else {
            throw unsupported("a stored property the gate did not check: \(name)")
        }
        return field
    }

    /// The type of the author's stored property `name`: its structure from the gate, its spelling as written.
    func stateFieldType(named name: String) throws -> EmitterType {
        EmitterType(try checkedStateField(named: name).type, authored: model.surface.authoredStruct?.stateTypes[name])
    }

    /// The type of the author's stored property `id`: its structure from the gate, its spelling as written.
    func stateFieldType(_ id: FieldID) -> EmitterType {
        let field = checked.fields[id.index]
        return EmitterType(field.type, authored: model.surface.authoredStruct?.stateTypes[field.name.unescapedSwift])
    }

    /// A state where no step can be taken is a deadlock, unless the model has no steps at all: a model with state and no
    /// steps is checked on its starting states.
    var checksDeadlock: Bool { !checked.actions.isEmpty }

    /// The case of the generated `Action` enum for the checked action at `index` (into `checked.actions`), with the
    /// argument label of each of its parameters; nil for a held member's operation, which is the member's own case.
    func actionCase(of index: Int) -> GeneratedMachineAPI.Action? {
        model.api.actions.first { $0.checkedIndex == index }
    }
}
