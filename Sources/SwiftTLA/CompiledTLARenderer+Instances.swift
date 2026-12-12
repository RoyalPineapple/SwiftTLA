import TLAPlusSyntax

extension CompiledTLARenderer {
    /// An imported operator's parameters use mathematical values, outside any enclosing action's local bindings.
    func importedInstance(_ imported: ImportedInstance) throws -> TLAModuleSource.Section {
        var declarations = self
        declarations.configuredInt64 = nil
        declarations.outlineValues = [:]
        declarations.outlineParameters = [:]
        return try declarations.moduleInstance(imported.instance)
    }

    func instanceDeclaration(_ instance: CompiledModuleInstanceLayout, arguments: [CompiledModuleArgument]) throws -> TLAModuleSource.Section {
        let name = moduleNames[instance.moduleName] ?? instance.moduleName
        let bindings = try arguments.map { argument in
            try (argument.parameter, stateSource(argument.value))
        }
        return try .instance(instance.formalName, of: name, bindings: bindings)
    }
}

extension TLAModuleSource.Section {
    func forwarding(_ member: String, as definition: String, through alias: String) -> Self {
        if case .syntax(let nodes) = self, case .instance(let instance)? = nodes.first,
           let name = try? IdentifierSyntax(validating: member),
           let op = try? OperatorDeclSyntax(definition, body: instance.reference(to: name)) {
            return .syntax(DeclListSyntax([.definition(op)]))
        }
        return .rendered("\(definition) == \(alias)!\(member)")
    }

    static func instance(_ alias: String, of module: String,
                         bindings: [(String, TLAExpressionSource)]) throws -> Self {
        let substitutions = bindings.compactMap { name, operand -> SubstitutionSyntax? in
            guard case .syntax(let expression) = operand,
                  let id = try? IdentifierSyntax(validating: name) else { return nil }
            return SubstitutionSyntax(id, value: expression)
        }
        if substitutions.count == bindings.count, let id = try? IdentifierSyntax(validating: module),
           (try? IdentifierSyntax(validating: alias)) != nil {
            let instance = try InstanceDeclSyntax(alias, module: id, substitutions: substitutions)
            return .syntax(DeclListSyntax([.instance(instance)]))
        }
        // Only unmigrated operands and names outside the library's identifier grammar.
        let replacements = bindings.map { "\($0.0) <- \($0.1)" }
        return .rendered("\(alias) == INSTANCE \(module)" +
            (replacements.isEmpty ? "" : " WITH " + replacements.joined(separator: ", ")))
    }
}
