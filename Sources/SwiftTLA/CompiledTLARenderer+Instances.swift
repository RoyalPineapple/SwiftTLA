import TLAPlusSyntax

extension CompiledTLARenderer {
    /// An imported operator's parameters use mathematical values, outside any enclosing action's local bindings.
    func importedInstance(_ imported: ImportedInstance) throws -> String {
        var declarations = self
        declarations.configuredInt64 = nil
        declarations.outlineValues = [:]
        declarations.outlineParameters = [:]
        return try declarations.moduleInstance(imported.instance)
    }

    func instanceDeclaration(_ instance: CompiledModuleInstanceLayout, arguments: [CompiledModuleArgument]) throws -> String {
        let name = moduleNames[instance.moduleName] ?? instance.moduleName
        if let substitutions = try substitutions(for: arguments) {
            let declaration = try InstanceDeclSyntax(instance.formalName,
                module: IdentifierSyntax(validating: name), substitutions: substitutions)
            return DeclListSyntax([.instance(declaration)]).description
        }

        // Unmigrated expressions must preserve the state renderer's scoping and configured arithmetic.
        let bindings = try arguments.map { "\($0.parameter) <- \(try state($0.value))" }
        return "\(instance.formalName) == INSTANCE \(name) WITH " + bindings.joined(separator: ", ")
    }

    private func substitutions(for arguments: [CompiledModuleArgument]) throws -> [SubstitutionSyntax]? {
        var substitutions: [SubstitutionSyntax] = []
        for argument in arguments {
            guard let value = try substitutionValue(argument.value) else { return nil }
            substitutions.append(try SubstitutionSyntax(IdentifierSyntax(validating: argument.parameter), value: value))
        }
        return substitutions
    }

    private func substitutionValue(_ expression: CompiledExpression) throws -> ExprSyntax? {
        guard outlineValues[expression] == nil, outlineParameters[expression.operation] == nil else { return nil }
        switch expression.operation {
        case .stateVariable(let id): return try .reference(IdentifierSyntax(validating: variableName(id)))
        case .boundValue(let id): return try .reference(IdentifierSyntax(validating: binderName(id)))
        case .value(.integer(let value)) where configuredInt64 == nil && value >= 0: return .integer(UInt(value))
        case .value(.boolean(let value)): return .boolean(value)
        case .value(.constant(let name)):
            return try .reference(IdentifierSyntax(validating: modelValueSymbols[name] ?? name))
        case .setLiteral:
            return try modelValueSet(expression.children.compactMap {
                if case .value(.constant(let name)) = $0.operation { return name }
                return nil
            }, count: expression.children.count)
        case .value(.set(let members)):
            return try modelValueSet(members.compactMap {
                if case .constant(let name) = $0 { return name }
                return nil
            }, count: members.count)
        default: return nil
        }
    }

    private func modelValueSet(_ names: [String], count: Int) throws -> ExprSyntax? {
        guard names.count == count else { return nil }
        let symbols = names.map { modelValueSymbols[$0] ?? $0 }.sorted()
        let members = try symbols.map { try ExprSyntax.reference(IdentifierSyntax(validating: $0)) }
        return SetEnumerationExprSyntax(elements: members).expression
    }
}
