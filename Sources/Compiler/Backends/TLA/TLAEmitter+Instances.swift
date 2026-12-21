import enum SwiftTLAGateCore.Gate
import TLAPlusParser
import TLAPlusSyntax
import TLAPlusSyntaxBuilder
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
    /// One declaration: a tree when the source parses without diagnostics, otherwise the source.
    static func declaration(_ source: String) -> Self {
        let declaration = DeclSyntax(stringLiteral: source)
        guard !declaration.hasError, declaration.description == source else { return .rendered(source) }
        return .syntax([declaration])
    }

    /// One declaration built around the spelling's expression trees.
    static func assembled(_ spelling: TLASpelling) throws -> Self {
        guard let declaration = DeclSyntax.assembled(spelling) else { throw TLASyntaxAssemblyError(spelling: spelling.text) }
        return .syntax([declaration])
    }

    /// One declaration read from short generated text.
    static func parsed(_ text: String) throws -> Self {
        try .assembled(TLASpelling(text: text))
    }

    /// The alias of a typed `INSTANCE` declaration.
    var instanceAlias: String? {
        guard case .syntax(let nodes) = self, let instance = nodes.first?.as(ModuleDefinitionDeclSyntax.self) else { return nil }
        return instance.signature.name.text
    }

    func forwarding(_ member: String, as definition: String, through alias: String) throws -> Self {
        guard TLAModuleSource.syntaxIdentifier(member) != nil, TLAModuleSource.syntaxIdentifier(alias) != nil,
              TLAModuleSource.syntaxIdentifier(definition) != nil else {
            throw CompilationDiagnostic(code: .invalidFormalDeclaration, stage: .rendering,
                path: "instance.\(alias).forwarding.\(definition)", expected: "a valid formal alias, member and definition name",
                actual: "\(definition) == \(alias)!\(member)", nextSafeAction: "Use valid formal names for the forwarded definition.")
        }
        return .declaration("\(definition) == \(instanceAlias ?? alias)!\(member)")
    }

    static func instance(_ alias: String, of module: String,
                         bindings: [(String, TLAExpressionSource)]) throws -> Self {
        let names = bindings.compactMap { TLAModuleSource.syntaxIdentifier($0.0) }
        guard TLAModuleSource.syntaxIdentifier(alias) != nil, Gate.validModuleName(module),
              names.count == bindings.count else {
            throw CompilationDiagnostic(code: .invalidFormalDeclaration, stage: .rendering,
                path: "instance.\(alias)",
                expected: "a valid instance alias, module name and substitution parameter names",
                actual: "alias '\(alias)', module '\(module)', parameters \(bindings.map(\.0))",
                nextSafeAction: "Use valid formal names and resolve the module instance again.")
        }
        let replacements = bindings.map { "\($0.0) <- \($0.1)" }
        let source = "\(alias) == INSTANCE \(module)"
            + (replacements.isEmpty ? "" : " WITH " + replacements.joined(separator: ", "))
        // Keep the whole instance at the source boundary when an operand is not one expression.
        guard try bindings.allSatisfy({ try substitutionExpression($0.1) != nil }) else { return .rendered(source) }
        return .declaration(source)
    }

    static func substitutionExpression(_ operand: TLAExpressionSource) throws -> ExprSyntax? {
        operand.expression
    }
}
