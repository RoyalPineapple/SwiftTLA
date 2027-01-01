import typealias SwiftTLACheckedModel.FieldID

/// A value the machine keeps beside the author's stored properties.
package enum HiddenField: Hashable, Sendable {
    /// Where a process stands, a value it keeps between its turns, or whether it waits: a checked field of the process's
    /// plan.
    case process(FieldID)
    /// The outputs the last step asked for, which the state keeps until they are delivered.
    case outputs
}

extension MacroCompilation {
    /// The fields the machine keeps beside the author's stored properties: for each of the model's own processes in the
    /// order the author declared them, where it stands (unless its plan never needs it), the values it keeps and whether
    /// it waits; then the outputs.
    package var hiddenFields: [HiddenField] {
        var fields: [HiddenField] = []
        for process in ownProcesses {
            guard let plan = process.plan else { continue }
            if !plan.canOmitPosition { fields.append(.process(process.position)) }
            fields += plan.locals.map { .process($0.field) }
            if let waiting = plan.waiting { fields.append(.process(waiting)) }
        }
        if hasOutputs { fields.append(.outputs) }
        return fields
    }

    /// The model says what it asks of the world (`@Outputs`), or the gate keeps a field for the outputs.
    package var hasOutputs: Bool { effectsType != nil || checked.fields.contains { $0.storage == .effects } }

    /// The machine has a state to project: the author's stored properties or fields of its own.
    package var projectsState: Bool { !api.variables.isEmpty || !hiddenFields.isEmpty }

    /// A refinement carries the fields the machine keeps beside the author's, for a model that is not part of another.
    package var carriesStorage: Bool { surface.authoredStruct != nil && !surface.isOwnPart && !hiddenFields.isEmpty }
}
