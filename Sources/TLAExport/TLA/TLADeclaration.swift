import SwiftTLAIntegerEncoding
import TLAPlusSyntax

/// One unit of a module: a `VARIABLES` line or an operator definition.
public struct TLADeclaration: Sendable {
    let syntax: DeclSyntax

    /// `VARIABLES a, b`.
    public static func variables(_ names: [TLAName]) -> TLADeclaration {
        precondition(!names.isEmpty, "A VARIABLES declaration names at least one variable")
        let last = names.count - 1
        let list = NameListSyntax(names.enumerated().map { index, name in
            NameElementSyntax(
                name: .identifier(name.text), trailingComma: index == last ? nil : .commaToken(trailingTrivia: .space))
        })
        return TLADeclaration(syntax: DeclSyntax(VariableDeclSyntax(
            variableSpecifier: .keyword(names.count == 1 ? .VARIABLE : .VARIABLES, trailingTrivia: .space), names: list)))
    }

    /// `CONSTANT a, b`.
    public static func constants(_ names: [TLAName]) -> TLADeclaration {
        precondition(!names.isEmpty, "A CONSTANT declaration names at least one constant")
        let last = names.count - 1
        let list = ConstantItemListSyntax(names.enumerated().map { index, name in
            ConstantItemSyntax(
                declarator: .identifier(IdentifierDeclaratorSyntax(name: .identifier(name.text))),
                trailingComma: index == last ? nil : .commaToken(trailingTrivia: .space))
        })
        return TLADeclaration(syntax: DeclSyntax(ConstantDeclSyntax(
            constantSpecifier: .keyword(names.count == 1 ? .CONSTANT : .CONSTANTS, trailingTrivia: .space), items: list)))
    }

    /// Declare an operator before its definition so the body may call it.
    static func recursive(_ name: TLAName, arity: Int) -> TLADeclaration {
        let parameters = (0..<arity).map { index in
            PlaceholderSyntax(trailingComma: index + 1 == arity ? nil : .commaToken(trailingTrivia: .space))
        }
        let signature = IdentifierDeclaratorSyntax(name: .identifier(name.text),
            arity: ArityClauseSyntax(placeholders: PlaceholderListSyntax(parameters)))
        let item = ConstantItemSyntax(declarator: .identifier(signature))
        return TLADeclaration(syntax: DeclSyntax(RecursiveDeclSyntax(
            recursiveKeyword: .keyword(.RECURSIVE, trailingTrivia: .space), items: ConstantItemListSyntax([item]))))
    }

    /// `ASSUME condition`: TLC checks it once, before any state.
    public static func assume(_ condition: TLA) -> TLADeclaration {
        TLADeclaration(syntax: DeclSyntax(AssumptionDeclSyntax(
            assumeSpecifier: .keyword(.ASSUME, trailingTrivia: .space), body: condition.syntax)))
    }

    /// `name == INSTANCE Module WITH a <- x, b <- y`.
    public static func instance(_ name: TLAName, of module: TLAName, with substitutions: [(TLAName, TLA)]) -> TLADeclaration {
        let last = substitutions.count - 1
        let list = SubstitutionListSyntax(substitutions.enumerated().map { index, pair in
            SubstitutionSyntax(
                target: .identifier(pair.0.text, trailingTrivia: .space), substitute: .substitute("<-", trailingTrivia: .space),
                replacement: .init(pair.1.binding == .open ? pair.1.bracketed : pair.1.syntax),
                trailingComma: index == last ? nil : .commaToken(trailingTrivia: .space))
        })
        return TLADeclaration(syntax: DeclSyntax(ModuleDefinitionDeclSyntax(
            signature: IdentifierLHSSyntax(name: .identifier(name.text)),
            defineEquals: .defineEquals("==", leadingTrivia: .space, trailingTrivia: .space),
            instantiation: InstantiationSyntax(
                instanceKeyword: .keyword(.INSTANCE, trailingTrivia: .space), moduleName: .identifier(module.text),
                withClause: substitutions.isEmpty ? nil : WithClauseSyntax(
                    withKeyword: .keyword(.WITH, leadingTrivia: .space, trailingTrivia: .space), substitutions: list)))))
    }

    /// `name(p, q) == body`.
    public static func define(_ name: TLAName, parameters: [TLAName] = [], as body: TLA) -> TLADeclaration {
        let last = parameters.count - 1
        let clause = parameters.isEmpty ? nil : ParameterClauseSyntax(
            parameters: ParameterListSyntax(parameters.enumerated().map { index, parameter in
                ParameterSyntax(
                    declarator: .identifier(IdentifierDeclaratorSyntax(name: .identifier(parameter.text))),
                    trailingComma: index == last ? nil : .commaToken(trailingTrivia: .space))
            }))
        // A bulleted body starts on its own line, so nothing follows `==` on the first.
        let bulleted = body.syntax.is(ConjunctionExprSyntax.self) || body.syntax.is(DisjunctionExprSyntax.self)
        return TLADeclaration(syntax: DeclSyntax(OperatorDeclSyntax(
            signature: .identifier(IdentifierLHSSyntax(name: .identifier(name.text), parameterClause: clause)),
            defineEquals: .defineEquals("==", leadingTrivia: .space, trailingTrivia: bulleted ? [] : .space),
            body: body.syntax)))
    }
}

/// A whole module as a syntax tree.
public struct TLAModule: Sendable {
    public let syntax: ModuleDeclSyntax

    public init(name: TLAName, extending modules: [TLAName], _ declarations: [TLADeclaration]) {
        self.init(name: name, extending: modules, declarations, wordDefinitions: [])
    }

    init(name: TLAName, extending modules: [TLAName], _ declarations: [TLADeclaration],
         wordDefinitions: [DeclSyntax], inheritsWords: Bool = false) {
        let marker: Trivia = wordDefinitions.isEmpty && !inheritsWords ? [] : [.newlines(1), .lineComment(ConfiguredInteger.declaration)]
        var seen = Set<TLAName>()
        let modules = modules.filter { seen.insert($0).inserted }
        let last = modules.count - 1
        let extends = modules.isEmpty ? nil : ExtendsClauseSyntax(
            extendsKeyword: .keyword(.EXTENDS, leadingTrivia: .newline, trailingTrivia: .space),
            modules: ModuleNameListSyntax(modules.enumerated().map { index, module in
                ModuleNameSyntax(
                    name: .identifier(module.text), trailingComma: index == last ? nil : .commaToken(trailingTrivia: .space))
            }))
        syntax = ModuleDeclSyntax(
            header: ModuleHeaderSyntax(
                openingDashes: .separator("----", trailingTrivia: .space),
                moduleKeyword: .keyword(.MODULE, trailingTrivia: .space),
                name: .identifier(name.text, trailingTrivia: .space),
                closingDashes: .separator("----", trailingTrivia: marker)),
            extendsClause: extends,
            units: UnitListSyntax(wordDefinitions.map { $0.with(\.leadingTrivia, .newline) }
                + declarations.map { $0.syntax.with(\.leadingTrivia, .newlines(2)) }),
            moduleEnd: .moduleEnd("====", leadingTrivia: .newline, trailingTrivia: .newline))
    }

    public var text: String { syntax.description }
}
