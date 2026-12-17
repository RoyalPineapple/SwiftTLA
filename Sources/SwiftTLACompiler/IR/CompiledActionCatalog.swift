import SwiftTLA

/// The ordered action records used by the type checker, specializer and both emitters.
package struct CompiledActionCatalog: RandomAccessCollection, Sendable {
    private var entries: [CompiledAction]

    fileprivate init(_ entries: [CompiledAction]) { self.entries = entries }

    package var startIndex: Int { entries.startIndex }
    package var endIndex: Int { entries.endIndex }
    package subscript(index: Int) -> CompiledAction { entries[index] }

    subscript(slot: CompiledProcessFairnessGroup.Argument) -> CompiledActionBinding {
        self[slot.action.ordinal].bindings[slot.index]
    }

    func bindProcessFairnessGroup(_ ids: [ActionID]) -> CompiledProcessFairnessGroup? {
        var members: [CompiledProcessFairnessGroup.Member] = []
        for id in ids {
            let positions = self[id.ordinal].bindings.indices
            guard let actor = positions.first else { return nil }
            let suffix = positions.dropFirst().map { CompiledProcessFairnessGroup.Argument(action: id, index: $0) }
            members.append(.init(actor: .init(action: id, index: actor), suffix: suffix))
        }
        guard let first = members.first else { return nil }
        return .init(population: first.actor, first: first, rest: Array(members.dropFirst()))
    }

    func traverse(
        mode: IRStructuralMode, observe: IRStructuralObserver, expression: IRStructuralExpression
    ) rethrows -> Self {
        switch mode {
        case .read:
            for action in entries {
                _ = try action.traverse(mode: mode, observe: observe, expression: expression)
            }
            return self
        case .rewrite:
            return try checkingOperands { try $0.traverse(mode: mode, observe: observe, expression: expression) }
        }
    }

    func checkingOperands(
        _ check: (CompiledAction) throws -> (bindings: [CompiledActionBinding], body: IRAction)
    ) rethrows -> Self {
        try Self(entries.map { action in
            let checked = try check(action)
            return action.replacing(bindings: checked.bindings, body: checked.body)
        })
    }

    mutating func outlineGuards(checkingRegisters: Bool) {
        for index in entries.indices where entries[index].guardOutlining == nil {
            entries[index].guardOutlining = GuardOutlining(entries[index], checkingRegisters: checkingRegisters)
        }
    }

    mutating func resolveNames(reserving names: Set<String>, preservingDirectNext: Bool) {
        var used = names.union(["Init", "Next", "Spec", "vars", "StateConstraint", "ActionConstraint"])
        if contains(where: \.isTermination) { used.insert("Terminating") }
        if preservingDirectNext { used.remove("Next") }
        for index in entries.indices {
            let action = entries[index]
            let stem = action.renderedName
            if action.isTermination, stem == "Terminating", !names.contains(stem) {
                used.remove(stem)
            }
            var name = stem
            var suffix = 2
            while !used.insert(name).inserted {
                name = "\(stem)__\(suffix)"
                suffix += 1
            }
            entries[index].renderedName = name
        }
    }
}

/// A nonempty set of process turns sharing the same actor population.
package struct CompiledProcessFairnessGroup: Hashable, Sendable {
    struct Argument: Hashable, Sendable {
        let action: ActionID
        let index: Int

        fileprivate init(action: ActionID, index: Int) {
            self.action = action
            self.index = index
        }
    }

    struct Member: Hashable, Sendable {
        let actor: Argument
        let suffix: [Argument]

        var action: ActionID { actor.action }

        fileprivate init(actor: Argument, suffix: [Argument]) {
            self.actor = actor
            self.suffix = suffix
        }
    }

    // Resolve the original population even if a profile omits the turn that declared this binding.
    let population: Argument
    private let first: Member
    private let rest: [Member]

    var members: [Member] { [first] + rest }

    fileprivate init(population: Argument, first: Member, rest: [Member]) {
        self.population = population
        self.first = first
        self.rest = rest
    }

    func excluding(_ actions: Set<ActionID>) -> Self? {
        let retained = members.filter { !actions.contains($0.action) }
        guard let first = retained.first else { return nil }
        return .init(population: population, first: first, rest: Array(retained.dropFirst()))
    }
}

package struct CompiledAction: Sendable {
    package let id: ActionID
    package let declaration: CompiledDeclaration
    package fileprivate(set) var renderedName: String
    package let isTermination: Bool
    package let bindings: [CompiledActionBinding]
    package let body: IRAction
    package fileprivate(set) var guardOutlining: GuardOutlining?

    fileprivate func replacing(bindings: [CompiledActionBinding], body: IRAction) -> Self {
        .init(id: id, declaration: declaration, renderedName: renderedName, isTermination: isTermination,
            bindings: bindings, body: body)
    }
}

/// Registers names before lowering, so an action may read a later action's enabledness.
/// The originating scope is used only while binding definitions and never reaches the program or its outputs.
struct SourceActionDeclarations {
    fileprivate final class Scope {}

    struct Entry {
        fileprivate let scope: Scope
        fileprivate let ordinal: Int
        let source: NamedAction
        let renderedName: String

        var id: ActionID { .init(ordinal: ordinal) }

        var declaration: CompiledDeclaration {
            .init(kind: .action, name: source.name, sourceOffset: nil)
        }

        func definition(bindings: [CompiledActionBinding], body: IRAction) -> Definition {
            Definition(entry: self, bindings: bindings, body: body)
        }
    }

    struct Definition {
        fileprivate let entry: Entry
        fileprivate let bindings: [CompiledActionBinding]
        fileprivate let body: IRAction
    }

    private let scope: Scope
    let entries: [Entry]
    private let names: [String: Int]

    init(_ actions: [NamedAction], controlLocations: [CompiledControlLocation]) {
        let preferredNames = Self.preferredNames(for: actions, controlLocations: controlLocations)
        var used: Set<String> = []
        let scope = Scope()
        self.scope = scope
        entries = actions.enumerated().map { ordinal, action in
            let raw = (preferredNames[action.name] ?? action.name).unicodeScalars.map { scalar -> String in
                switch scalar.value {
                case 48...57, 65...90, 97...122, 95: String(scalar)
                default: "_"
                }
            }.joined()
            let candidate = raw.isEmpty ? "Action" : (raw.first?.isNumber == true ? "_\(raw)" : raw)
            let stem = tlaDeclarationStem(isTLADeclarationName(candidate) ? candidate : "_\(candidate)")
            var renderedName = stem.isEmpty ? "Action" : stem
            var suffix = 2
            while !used.insert(renderedName).inserted {
                renderedName = "\(stem)__\(suffix)"
                suffix += 1
            }
            return .init(scope: scope, ordinal: ordinal, source: action, renderedName: renderedName)
        }
        // The driver diagnoses repeated source names before lowering. Identity encoding also calls this for invalid input.
        names = Dictionary(entries.map { ($0.source.name, $0.ordinal) }, uniquingKeysWith: { first, _ in first })
    }

    func entry(named name: String) -> Entry? { names[name].map { entries[$0] } }

    func resolve(_ definitions: [Definition]) throws -> CompiledActionCatalog {
        var ordered = [CompiledAction?](repeating: nil, count: entries.count)
        for definition in definitions {
            let entry = definition.entry
            guard entry.scope === scope else {
                throw bindingDiagnostic(entry.source.name, "a definition from a foreign action declaration scope")
            }
            guard ordered[entry.ordinal] == nil else {
                throw bindingDiagnostic(entry.source.name, "more than one definition for the same action declaration")
            }
            ordered[entry.ordinal] = .init(id: entry.id, declaration: entry.declaration,
                renderedName: entry.renderedName, isTermination: entry.source.isTermination,
                bindings: definition.bindings, body: definition.body)
        }
        return try CompiledActionCatalog(ordered.enumerated().map { index, action in
            guard let action else {
                throw bindingDiagnostic(entries[index].source.name, "no definition for the action declaration")
            }
            return action
        })
    }

    private func bindingDiagnostic(_ name: String, _ detail: String) -> CompilationDiagnostic {
        .init(code: .compilationIdentityMismatch, stage: .lowering, path: "actions.\(name)",
            expected: "one definition from the originating action declaration", actual: detail,
            nextSafeAction: "Report this action binding failure.")
    }

    private static func preferredNames(
        for actions: [NamedAction], controlLocations: [CompiledControlLocation]
    ) -> [String: String] {
        let actionNames = Set(actions.map(\.name))
        let procedureControls = controlLocations.compactMap { label -> (qualified: String, label: String)? in
            guard case .procedure = label.owner else { return nil }
            return (qualified: label.renderedName, label: label.sourceName)
        }
        let labelCounts = Dictionary(grouping: procedureControls, by: \.label).mapValues(\.count)
        let unqualifiedActions = actionNames.subtracting(Set(procedureControls.map(\.qualified)))
        return Dictionary(uniqueKeysWithValues: procedureControls.compactMap { candidate -> (String, String)? in
            guard actionNames.contains(candidate.qualified),
                  labelCounts[candidate.label] == 1,
                  !unqualifiedActions.contains(candidate.label) else { return nil }
            return (candidate.qualified, candidate.label)
        })
    }
}
