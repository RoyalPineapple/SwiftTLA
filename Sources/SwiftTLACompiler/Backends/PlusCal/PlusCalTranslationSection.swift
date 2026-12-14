import PlusCalSyntax
import TLAPlusParser
import TLAPlusSyntax
import SwiftTLA

package struct PlusCalInitialSelectionNames: Sendable {
    let initial: String
    let specification: String
}

struct RenderedSpecificationDefinition: Sendable, Equatable {
    let name: String
    let frame: [String]
    let fairness: [TLAExpressionSource]

    func source(named name: String? = nil, startingWith initial: String = "Init") throws -> TLAModuleSource.Section {
        let variables = try frame.map { ExprSyntax.reference(try IdentifierSyntax(validating: $0)) }
        let next = ExprSyntax.reference(try IdentifierSyntax(validating: "Next"))
        let stuttering = try ExprSyntax.alwaysStuttering(action: next, frame: variables.count == 1 ? variables[0] : .tuple(variables))
        let initial = ExprSyntax.reference(try IdentifierSyntax(validating: initial))
        return try Self.definition(named: name ?? self.name, predicates: [.syntax(initial), .syntax(stuttering)] + fairness)
    }

    static func initialization(named name: String = "Init",
                               predicates: [TLAExpressionSource]) throws -> TLAModuleSource.Section {
        try definition(named: name, predicates: predicates)
    }

    static func definition(named name: String, predicates: [TLAExpressionSource],
                           junction: JunctionListExprSyntax.Junction = .and) throws -> TLAModuleSource.Section {
        let name = try IdentifierSyntax(validating: name)
        let (emptyValue, bullet) = switch junction {
        case .and: (true, "/\\")
        case .or: (false, "\\/")
        }
        let expressions = predicates.compactMap(\.expression)
        guard expressions.count == predicates.count, expressions.allSatisfy(isInlineOperand) else {
            // Legacy clauses arrive in their final layout. The library junction builder
            // also moves multiline operands to a new line and may reindent them.
            if predicates.count == 1 { return .rendered("\(name.text) == \(predicates[0])") }
            return .rendered((["\(name.text) =="] + predicates.map { "  \(bullet) \($0)" }).joined(separator: "\n"))
        }
        let body: ExprSyntax = switch expressions.count {
        case 0: .boolean(emptyValue)
        case 1: expressions[0]
        default: try JunctionListExprSyntax(junction: junction, elements: expressions).expression
        }
        return try .syntax(DeclListSyntax([.definition(OperatorDeclSyntax(name.text, body: body))]))
    }

    private static func isInlineOperand(_ expression: ExprSyntax) -> Bool {
        if case .junctionList = expression.expressionKind { return false }
        let tokens = expression.tokens()
        return tokens.first?.leadingTrivia.isEmpty == true && tokens.allSatisfy { token in
            !token.leadingTrivia.contains(10) && !token.leadingTrivia.contains(13)
        }
    }
}

/// The text between `\* BEGIN TRANSLATION` and `\* END TRANSLATION` in an exported PlusCal file.
///
/// It is our translation of the algorithm: the formal module that the compiler rendered for the same
/// program, without the declarations that the PlusCal file states outside the translation. Those are the
/// constants, assumptions and definitions before the algorithm, and the properties after it. The official
/// translator replaces this text with its own translation, so the two can be checked against each other.
enum PlusCalTranslationSection {
    typealias Section = TLAModuleSource.Section

    /// Marks the compiler's ordered translation declarations as one replaceable PlusCal region.
    static func markedSections(_ sections: [Section]) -> [Section] {
        [.trivia(.beginTranslation)] + sections + [.trivia(.endTranslation)]
    }

    struct SpecificationSelection {
        let original: String
        let profile: String
    }

    struct InitialSelection {
        let names: PlusCalInitialSelectionNames
        let specification: String
        let ordinaryPredicates: [TLAExpressionSource]
        let selectedPredicates: [TLAExpressionSource]
    }

    /// Splits the module between the translation and the declarations after it.
    ///
    /// A declaration after the translation that the translation itself uses (an initial-state predicate,
    /// for one) stays in the translation, since TLA+ has no forward references.
    /// - Parameters:
    ///   - body: the ordered declarations and separators supplied to the formal module writer.
    ///   - before: the declarations that the PlusCal file states outside the translation and the translation never uses.
    ///   - after: the declarations that the PlusCal file states after the translation.
    ///   - definitions: the emitted behavior specifications, before choosing a profile or start.
    static func split(
        body: [Section], before: [String], after: [String],
        definitions: [RenderedSpecificationDefinition] = [],
        selecting specification: SpecificationSelection? = nil,
        initialSelection: InitialSelection? = nil) throws -> (translation: [Section], after: [String]) {
        var body = try body.filter(InspectedSection.hasContent).map(InspectedSection.init)
        if let specification {
            guard let baseline = body.firstIndex(where: { $0.names == [specification.original] }),
                  let profile = body.firstIndex(where: { $0.names == [specification.profile] }), baseline != profile,
                  let definition = definitions.first(where: { $0.name == specification.profile }) else {
                throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                    path: "plusCal.fairnessProfile", expected: "distinct base and selected specification definitions",
                    actual: "missing definition for \(specification.original) or \(specification.profile)",
                    nextSafeAction: "Compile the PlusCal export from the model with the selected fairness profile.")
            }
            // The profile is already encoded in the PlusCal labels. The translator replaces the
            // embedded translation and writes its selected behavior under this same name.
            body[baseline] = try InspectedSection(definition.source(named: "Spec"))
            body.remove(at: profile)
        }
        let before = try before.map { try InspectedSection(.rendered($0)) }
        var after = try after.map { try InspectedSection(.rendered($0)) }
        if let selection = initialSelection {
            let specificationName = specification?.profile ?? selection.specification
            guard let initial = body.firstIndex(where: { $0.names == ["Init"] }),
                  let definition = definitions.first(where: { $0.name == specificationName }) else {
                throw invalidInitialSelection()
            }
            // These declarations must survive replacement of the compiler's translation. The
            // selected predicate follows its authored invariant, which remains outside as well.
            after.append(try InspectedSection(RenderedSpecificationDefinition.initialization(named: selection.names.initial,
                predicates: selection.selectedPredicates)))
            after.append(try InspectedSection(definition.source(named: selection.names.specification,
                startingWith: selection.names.initial)))
            body[initial] = try InspectedSection(
                RenderedSpecificationDefinition.initialization(predicates: selection.ordinaryPredicates))
        }
        while true {
            let translation = retained(body: body, outside: before + after)
            let used = translation.reduce(into: Set<String>()) { $0.formUnion($1.references) }
            let remaining = after.filter { $0.names.isDisjoint(with: used) }
            if remaining.count == after.count {
                var sections: [Section] = []
                for declaration in translation {
                    if !sections.isEmpty { sections.append(.rendered("")) }
                    sections.append(declaration.section)
                }
                return (sections, remaining.map { $0.section.text })
            }
            after = remaining
        }
    }

    static func invalidInitialSelection() -> CompilationDiagnostic {
        .init(code: .compilationIdentityMismatch, stage: .rendering, path: "plusCal.initialStates",
            expected: "the compiled Init and its specification", actual: "missing selected initialization",
            nextSafeAction: "Compile the PlusCal export from the model with the selected initial predicate.")
    }

    /// - Parameters:
    ///   - body: the rendered declarations of the formal module.
    ///   - outside: the declarations that the PlusCal file states before or after the translation.
    private static func retained(body: [InspectedSection], outside: [InspectedSection]) -> [InspectedSection] {
        let outsideText = Set(outside.map { $0.section.text })
        let outsideNames = outside.reduce(into: Set<String>()) { $0.formUnion($1.names) }
        return body.filter {
            ($0.names.isEmpty || !$0.names.isSubset(of: outsideNames)) && !outsideText.contains($0.section.text)
        }
    }

    private struct InspectedSection {
        let section: Section
        let names: Set<String>
        let references: Set<String>

        init(_ section: Section) throws {
            self.section = section
            switch section {
            case .syntax(let declarations):
                (names, references) = Self.inspect(declarations.positionedElements)
            case .syntaxFragment(_, let node):
                names = []
                references = Self.references(in: [node])
            case .trivia:
                names = []
                references = []
            case .rendered(let legacy):
                let parsed = TLAPlusParser.Parser.parseDeclarationList(source: legacy)
                do {
                    let declarations = try parsed.requireCompleteSyntax()
                    (names, references) = Self.inspect(declarations.positionedElements)
                } catch is ParseDiagnostic {
                    (names, references) = Self.recovered(parsed.root)
                } catch FragmentParseError.incompleteSyntax {
                    (names, references) = Self.recovered(parsed.root)
                }
            }
        }

        static func hasContent(_ section: Section) -> Bool {
            switch section {
            case .syntax(let declarations): !declarations.isEmpty
            case .syntaxFragment(let prefix, let node): !prefix.isEmpty || node.totalLength.utf8Length != 0
            case .trivia(let trivia): !trivia.description.isEmpty
            case .rendered(let legacy): !legacy.isEmpty
            }
        }

        private static func inspect(_ declarations: [Syntax]) -> (Set<String>, Set<String>) {
            (Set(declarations.compactMap(name)), references(in: declarations))
        }

        private static func name(_ declaration: Syntax) -> String? {
            switch PlusCalSyntax.DefinitionSyntax(declaration) {
            case .operator(let definition)?: identifier(definition.nameToken._syntaxNode)
            case .instance(let definition)?: identifier(definition.nameToken._syntaxNode)
            case .function(let definition)?: identifier(definition.nameToken._syntaxNode)
            case .local(let local)?: name(local.declarationNode)
            default: nil
            }
        }

        private static func identifier(_ node: Syntax) -> String? {
            guard let token = TokenSyntax(node), token.tokenKind == .identifier else { return nil }
            return token.text
        }

        private static func references(in nodes: [Syntax]) -> Set<String> {
            var pending = nodes
            var references: Set<String> = []
            while let node = pending.popLast() {
                if let reference = DeclReferenceExprSyntax(node), reference.baseName.tokenKind == .identifier {
                    references.insert(reference.baseName.text)
                } else if let qualified = QualifiedReferenceExprSyntax(node) {
                    if let qualifier = identifier(qualified.qualifier) {
                        references.insert(qualifier)
                    } else {
                        pending.append(qualified.qualifier)
                    }
                } else {
                    pending.append(contentsOf: node.children(viewMode: .sourceAccurate))
                }
            }
            return references
        }

        // The library cannot strictly parse every legacy declaration. Keep the
        // original section and conservatively recognize names from the recovered
        // declaration headers and identifier tokens. Trivia and literal contents
        // never supply identifiers.
        private static func recovered(_ fragment: Syntax) -> (Set<String>, Set<String>) {
            let declarations = fragment.children(viewMode: .sourceAccurate)
                .first(where: { $0.kind == .declarationList })?.children(viewMode: .sourceAccurate) ?? []
            let identifiers = fragment.tokens(viewMode: .sourceAccurate).filter { $0.tokenKind == .identifier }.map(\.text)
            return (Set(declarations.compactMap(name)), Set(identifiers))
        }
    }
}
