import TLAPlusParser
import TLAPlusSyntax
import SwiftTLA

extension TLAEmitter {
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
    func forwarding(_ member: String, as definition: String, through alias: String) throws -> Self {
        guard let name = TLAModuleSource.syntaxIdentifier(member),
              let qualifier = TLAModuleSource.syntaxIdentifier(alias),
              let declarationName = TLAModuleSource.syntaxIdentifier(definition) else {
            throw CompilationDiagnostic(code: .invalidFormalDeclaration, stage: .rendering,
                path: "instance.\(alias).forwarding.\(definition)", expected: "a valid formal alias, member and definition name",
                actual: "\(definition) == \(alias)!\(member)", nextSafeAction: "Use valid formal names for the forwarded definition.")
        }
        let body: ExprSyntax = if case .syntax(let nodes) = self, case .instance(let instance)? = nodes.first {
            instance.reference(to: name)
        } else {
            QualifiedReferenceExprSyntax(qualifier: qualifier, member: name).expression
        }
        let declaration = try OperatorDeclSyntax(declarationName.text, body: body)
        return .syntax(DeclListSyntax([.definition(declaration)]))
    }

    static func instance(_ alias: String, of module: String,
                         bindings: [(String, TLAExpressionSource)]) throws -> Self {
        func legacyInstance() -> Self {
            let replacements = bindings.map { "\($0.0) <- \($0.1)" }
            return .rendered("\(alias) == INSTANCE \(module)"
                + (replacements.isEmpty ? "" : " WITH " + replacements.joined(separator: ", ")))
        }
        let names = bindings.compactMap { TLAModuleSource.syntaxIdentifier($0.0) }
        guard let aliasName = TLAModuleSource.syntaxIdentifier(alias),
              let moduleName = TLAModuleSource.syntaxModuleName(module),
              names.count == bindings.count else {
            throw CompilationDiagnostic(code: .invalidFormalDeclaration, stage: .rendering,
                path: "instance.\(alias)",
                expected: "a valid instance alias, module name and substitution parameter names",
                actual: "alias '\(alias)', module '\(module)', parameters \(bindings.map(\.0))",
                nextSafeAction: "Use valid formal names and resolve the module instance again.")
        }
        var substitutions: [SubstitutionSyntax] = []
        for (name, binding) in zip(names, bindings) {
            guard let expression = try Self.substitutionExpression(binding.1) else { return legacyInstance() }
            substitutions.append(SubstitutionSyntax(name, value: expression))
        }
        let instance = try InstanceDeclSyntax(aliasName.text, module: moduleName, substitutions: substitutions)
        return .syntax(DeclListSyntax([.instance(instance)]))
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
