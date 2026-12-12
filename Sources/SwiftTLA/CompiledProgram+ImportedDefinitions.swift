/// An operator of an imported module as the root module sees it: through EXTENDS, or through a named instance.
struct ImportedDefinition: Sendable, Equatable {
    /// The name a call in the root writes, including the path through any named instances.
    let name: String
    /// The definition line of the linked operator: the imported module's text with the instance's substitutions
    /// (or the import's configured replacements) applied, rendered from the untyped semantics.
    let text: String
    /// The named instance the operator is reached through, if any.
    let instance: ModuleInstanceID?
    /// The source name of the module that declares the operator.
    let module: String
}

/// A named instance of an imported module that the export can write as an `INSTANCE` line.
struct ImportedInstance: Sendable, Equatable {
    let formalName: String
    let module: String
    /// The `WITH` substitutions as the author wrote them, empty when there are none.
    let substitutions: String
    /// Whether a substitution reads a state variable. The PlusCal module writes its INSTANCE lines before the
    /// algorithm declares the variables, so such an instance is not written there.
    let readsState: Bool

    /// The line that declares the instance, with its module's exported name.
    func declaration(moduleNames: [String: String]) -> String {
        "\(formalName) == INSTANCE \(moduleNames[module] ?? module)" + (substitutions.isEmpty ? "" : " WITH \(substitutions)")
    }
}

/// Modules whose operators TLC replaces by Java code when the CommunityModules jar is on its class path.
/// A call by name into such a module could run that code instead of the exported text, so the root keeps its
/// own typed definition of every operator from a module with one of these names.
let communityModuleNamesWithOverrides: Set<String> = [
    "BagsExt", "Bitwise", "CSV", "Combinatorics", "DyadicRationals", "FiniteSetsExt", "Folds", "Functions",
    "GraphViz", "Graphs", "HTML", "IOUtils", "Json", "Randomization", "Relation", "SequencesExt", "ShiViz",
    "Statistics", "SVG", "TLCExt", "UndirectedGraphs", "VectorClocks"
]

extension CompiledTypeInputs {
    /// The linked operators of the imported modules, each with the text that a call by name would mean.
    /// A module that is configured with replacements, or has a CommunityModules name, is left out, and so is every
    /// module of a root whose model values need separate declaration symbols.
    func importedDefinitions() -> [OperatorID: ImportedDefinition] {
        let operators = semantics.operators
        let linked = Array(operators.formalDefinitionIDs.dropFirst(moduleMetadata.formalDefinitionCount))
            + Array(operators.recursiveFunctionIDs.dropFirst(moduleMetadata.recursiveFunctionCount))
        // A model value with a separate declaration symbol is written differently in the root and in an import.
        guard !linked.isEmpty, moduleMetadata.modelValueSymbols.isEmpty else { return [:] }
        let recursive = Set(operators.recursiveFunctionIDs)
        let configured = moduleImports.configuredModuleNames
            .union(semantics.formalModuleReplacements.map(\.moduleName))
        let renderer = CompiledTLARenderer(moduleName: moduleMetadata.name,
            reservedNames: moduleMetadata.modelValueNames.union(moduleMetadata.modelValueSymbols.values)
                .union(moduleMetadata.constants.map(\.name)),
            layout: layout, bindings: bindings, operators: operators, actions: semantics.behavior.actions,
            functions: [], parameterDomains: semantics.behavior.parameterDomains,
            modelValueSymbols: moduleMetadata.modelValueSymbols)
        var definitions: [OperatorID: ImportedDefinition] = [:]
        for id in linked {
            guard let name = bindings.operatorName(id) else { continue }
            let parts = name.split(separator: "!", omittingEmptySubsequences: false).map(String.init)
            let instance = parts.count > 1 ? layout.moduleInstances.first { $0.formalName == parts[0] } : nil
            let modules: [String]?
            if parts.count == 1 {
                modules = moduleImports.module(declaring: name).map { [$0] }
            } else if let instance, let operatorName = parts.last {
                modules = parts.count == 2 ? [instance.moduleName] : moduleImports.nestedOperatorModules(
                    declaring: operatorName, through: parts.dropFirst().dropLast(), startingAt: instance.moduleName)
            } else {
                modules = nil
            }
            guard let modules, let module = modules.last, modules.allSatisfy({
                      !configured.contains($0) && !communityModuleNamesWithOverrides.contains($0)
                          && !communityModuleNamesWithOverrides.contains(tlaDeclarationStem($0))
                  }),
                  let text = try? recursive.contains(id) ? renderer.recursiveFunction(id).body : renderer.formalDefinition(id)
            else { continue }
            definitions[id] = .init(name: name, text: text, instance: instance?.id, module: module)
        }
        return definitions
    }

    /// The named instances whose substitutions the export can write as the author did: each argument is built
    /// from values, state variables and model parameters with set, tuple, record and integer operators only.
    /// An argument that calls a definition or binds a name keeps the instance out of the export.
    func importedInstances() -> [ModuleInstanceID: ImportedInstance] {
        let renderer = CompiledTLARenderer(moduleName: moduleMetadata.name,
            reservedNames: moduleMetadata.modelValueNames.union(moduleMetadata.modelValueSymbols.values)
                .union(moduleMetadata.constants.map(\.name)),
            layout: layout, bindings: bindings, operators: semantics.operators, actions: semantics.behavior.actions,
            functions: [], parameterDomains: semantics.behavior.parameterDomains,
            modelValueSymbols: moduleMetadata.modelValueSymbols)
        let parameters = Set(layout.parameters.map(\.binder))
        func readsState(_ expression: CompiledExpression) -> Bool {
            var pending = [expression]
            while let node = pending.popLast() {
                if case .stateVariable = node.operation { return true }
                pending += node.children
            }
            return false
        }
        func isPlain(_ expression: CompiledExpression) -> Bool {
            var pending = [expression]
            while let node = pending.popLast() {
                switch node.operation {
                case .value, .stateVariable, .integerSet, .stringSet, .typeParameterValues, .add, .subtract, .multiply, .negate,
                     .setLiteral, .union, .intersection, .setDifference, .integerRange, .tupleLiteral, .recordLiteral:
                    break
                case .boundValue(let binder) where parameters.contains(binder): break
                default: return false
                }
                pending += node.children
            }
            return true
        }
        var instances: [ModuleInstanceID: ImportedInstance] = [:]
        for instance in semantics.moduleInstances {
            guard let declared = layout.moduleInstances.first(where: { $0.id == instance.id }),
                  instance.arguments.allSatisfy({ isPlain($0.value) }),
                  let arguments = try? instance.arguments.map({ "\($0.parameter) <- \(try renderer.state($0.value))" })
            else { continue }
            instances[instance.id] = .init(formalName: declared.formalName, module: declared.moduleName,
                substitutions: arguments.joined(separator: ", "),
                readsState: instance.arguments.contains { readsState($0.value) })
        }
        return instances
    }
}
