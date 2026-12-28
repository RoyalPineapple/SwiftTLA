import SwiftTLACheckedModel

/// Swift names indexed by their exact TLA+ spelling. The same mapping goes to the names file.
package struct ExportedNames: Equatable, Sendable {
    package let none: TLAName
    package let module: TLAName
    package let variables: [TLAName: String]
    package let actions: [TLAName: String]
    /// Fair reply operator to the hidden variable it toggles, separate from the authored state.
    package let replyWitnesses: [TLAName: TLAName]
    /// Action declaration order ties a checked action to its operator even
    /// when a process has several turns with the same Swift method name.
    package let orderedActions: [TLAName]
    /// Safety operators in the same declaration order. Only actions with obligations emit one.
    package let orderedActionsDefined: [TLAName]
    package let terminating: TLAName?

    init(_ names: Names, _ model: Model) {
        none = names.none
        module = names.module
        terminating = model.processes.isEmpty ? nil : names.terminating
        variables = Dictionary(uniqueKeysWithValues: zip(names.fields, model.fields.map(\.name.swift)))
        replyWitnesses = names.replyWitnesses
        orderedActions = names.actions
        orderedActionsDefined = names.actionsDefined
        actions = Dictionary(uniqueKeysWithValues: zip(names.actions, model.actions.map(\.name.swift)))
    }

    var json: String {
        func table(_ pairs: [TLAName: String]) -> String {
            pairs.sorted { $0.key.text < $1.key.text }.map { "    \(quoted($0.key.text)): \(quoted($0.value))" }.joined(separator: ",\n")
        }
        func quoted(_ text: String) -> String {
            "\"" + text.flatMap { $0 == "\"" || $0 == "\\" ? ["\\", $0] : [$0] } + "\""
        }
        return """
            {
              "module": \(quoted(module.text)),
              "variables": {
            \(table(variables))
              },
              "actions": {
            \(table(actions))
              }
            }

            """
    }
}
