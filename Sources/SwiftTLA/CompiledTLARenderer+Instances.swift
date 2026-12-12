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
            try (argument.parameter, substitutionOperand(argument.value))
        }
        return try .instance(instance.formalName, of: name, bindings: bindings)
    }

    func substitutionOperand(_ expression: CompiledExpression) throws -> TLAExpressionSource {
        var operand = expression
        while operand.operation == .convert { operand = operand.children[0] }
        if let local = outlineValues[operand] ?? outlineParameters[operand.operation] {
            return .reference(local)
        }
        switch operand.operation {
        case .stateVariable(let id): return try .reference(variableName(id))
        case .boundValue(let id): return try .reference(binderName(id))
        case .value(.integer(let value)) where configuredInt64 != nil:
            return .text(ConfiguredInt64.literal(value))
        case .value(let value):
            return try .literal(RenderedSpecification.renamingModelValues(value.rendered(using: layout),
                names: modelValueSymbols))
        case .setLiteral where expressionOutlines.uses[operand] == nil:
            let constants = operand.children.compactMap { child -> String? in
                guard case .value(.constant(let name)) = child.operation else { return nil }
                return name
            }
            if constants.count == operand.children.count {
                return .orderedSet(constants.map { .reference(modelValueSymbols[$0] ?? $0) })
            }
            fallthrough
        default:
            return try .text(state(operand))
        }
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
