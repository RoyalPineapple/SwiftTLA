import TLAPlusParser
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
        // The only fallible constructor inputs in a parameterless forwarding definition are its names.
        if let name = try? IdentifierSyntax(validating: member),
           let qualifier = try? IdentifierSyntax(validating: alias) {
            let body: ExprSyntax = if case .syntax(let nodes) = self, case .instance(let instance)? = nodes.first {
                instance.reference(to: name)
            } else {
                QualifiedReferenceExprSyntax(qualifier: qualifier, member: name).expression
            }
            if let declaration = try? OperatorDeclSyntax(definition, body: body) {
                return .syntax(DeclListSyntax([.definition(declaration)]))
            }
        }
        return .rendered("\(definition) == \(alias)!\(member)")
    }

    static func instance(_ alias: String, of module: String,
                         bindings: [(String, TLAExpressionSource)]) throws -> Self {
        func legacyInstance() -> Self {
            let replacements = bindings.map { "\($0.0) <- \($0.1)" }
            return .rendered("\(alias) == INSTANCE \(module)"
                + (replacements.isEmpty ? "" : " WITH " + replacements.joined(separator: ", ")))
        }
        do {
            let module = try IdentifierSyntax(validating: module)
            var substitutions: [SubstitutionSyntax] = []
            for (name, operand) in bindings {
                guard let expression = try Self.substitutionExpression(operand) else { return legacyInstance() }
                substitutions.append(try SubstitutionSyntax(IdentifierSyntax(validating: name), value: expression))
            }
            let instance = try InstanceDeclSyntax(alias, module: module, substitutions: substitutions)
            return .syntax(DeclListSyntax([.instance(instance)]))
        } catch SyntaxError.invalidIdentifier, SyntaxError.reservedIdentifier {
            return legacyInstance()
        }
    }

    static func substitutionExpression(_ operand: TLAExpressionSource) throws -> ExprSyntax? {
        switch operand {
        case .syntax(let expression):
            return expression
        case .text(let legacy):
            // Some expression families still arrive as legacy spelling. Keep
            // the whole instance at that boundary when the parser cannot
            // represent the operand or its trailing trivia as an expression.
            let parsed = TLAPlusParser.Parser.parseExpression(source: legacy)
            guard parsed.endOfFileToken.leadingTrivia.isEmpty else { return nil }
            do {
                return try parsed.requireCompleteSyntax()
            } catch is ParseDiagnostic {
                return nil
            } catch FragmentParseError.incompleteSyntax {
                return nil
            }
        }
    }
}
