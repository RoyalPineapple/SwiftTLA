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
        let variables = frame.count == 1 ? frame[0] : "<<\(frame.joined(separator: ", "))>>"
        let stuttering = TLAExpressionSource.assembled("[][Next]_\(raw: variables)")
        return try Self.definition(named: name ?? self.name, predicates: [.reference(initial), stuttering] + fairness)
    }

    static func initialization(named name: String = "Init",
                               predicates: [TLAExpressionSource]) throws -> TLAModuleSource.Section {
        try definition(named: name, predicates: predicates)
    }

    static func definition(named name: String, predicates: [TLAExpressionSource],
                           junction: TLAInfixOperator = .and) throws -> TLAModuleSource.Section {
        guard TLAModuleSource.syntaxIdentifier(name) != nil else {
            throw CompilationDiagnostic(code: .invalidFormalDeclaration, stage: .rendering,
                path: "definitions.\(name)", expected: "an unreserved TLA+ identifier", actual: name,
                nextSafeAction: "Choose a valid formal definition name.")
        }
        // Legacy clauses arrive in their final layout and stay source.
        let section: (String) -> TLAModuleSource.Section = predicates.allSatisfy { $0.expression != nil }
            ? TLAModuleSource.Section.declaration : TLAModuleSource.Section.rendered
        switch predicates.count {
        case 0: return section("\(name) == \(junction == .and ? "TRUE" : "FALSE")")
        case 1: return section("\(name) == \(predicates[0])")
        default: return section((["\(name) =="] + predicates.map { "  \(junction.rawValue) \($0)" }).joined(separator: "\n"))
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
        [.trivia(#"\* BEGIN TRANSLATION"#)] + sections + [.trivia(#"\* END TRANSLATION"#)]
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
            let translation = try retained(body: body, outside: before + after)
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
    private static func retained(body: [InspectedSection], outside: [InspectedSection]) throws -> [InspectedSection] {
        let outsideText = Set(outside.map { $0.section.text })
        let outsideNames = outside.reduce(into: Set<String>()) { $0.formUnion($1.names) }
        return try body.compactMap { declaration in
            guard declaration.names.isEmpty || !declaration.names.isSubset(of: outsideNames),
                  !outsideText.contains(declaration.section.text) else { return nil }
            guard case .syntax(let nodes) = declaration.section, nodes.count == 1,
                  var recursive = nodes.first?.as(RecursiveDeclSyntax.self) else { return declaration }

            // One signature list can precede both prelude functions and definitions that stay in the translation.
            var signatures = recursive.items.filter { item in
                guard case .identifier(let name) = item.declarator else { return true }
                return !outsideNames.contains(name.name.text)
            }
            if signatures.count == recursive.items.count { return declaration }
            guard let last = signatures.indices.last else { return nil }
            signatures[last].trailingComma = nil
            recursive.items = ConstantItemListSyntax(signatures)
            return try InspectedSection(.syntax([DeclSyntax(recursive)]))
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
                (names, references) = Self.inspect(declarations)
            case .syntaxFragment(_, let node):
                names = []
                references = Self.references(in: [node])
            case .trivia:
                names = []
                references = []
            case .rendered(let legacy):
                let module = Parser.parse(source: "---- MODULE Section ----\n\(legacy)\n====\n").module
                if module.hasError {
                    // Keep the original section and conservatively recognize names from the recovered
                    // declaration headers and identifier tokens. Trivia and literal contents never supply identifiers.
                    names = Set(module.units.compactMap(Self.name))
                    references = Set(module.units.flatMap { $0.tokens(viewMode: .sourceAccurate) }
                        .filter { if case .identifier = $0.tokenKind { true } else { false } }.map(\.text))
                } else {
                    (names, references) = Self.inspect(Array(module.units))
                }
            }
        }

        static func hasContent(_ section: Section) -> Bool {
            !section.text.isEmpty
        }

        private static func inspect(_ declarations: [DeclSyntax]) -> (Set<String>, Set<String>) {
            (Set(declarations.compactMap(name)), references(in: declarations.map(Syntax.init)))
        }

        private static func name(_ declaration: DeclSyntax) -> String? {
            if let definition = declaration.as(OperatorDeclSyntax.self) { return definition.definedName }
            if let instance = declaration.as(ModuleDefinitionDeclSyntax.self) { return instance.signature.name.text }
            return declaration.as(FunctionDeclSyntax.self)?.name.text
        }

        private static func references(in nodes: [Syntax]) -> Set<String> {
            var pending = nodes
            var references: Set<String> = []
            while let node = pending.popLast() {
                if let reference = node.as(GeneralIdentifierExprSyntax.self) {
                    if let qualifier = reference.prefixElements.first {
                        if let name = qualifier.name, case .identifier = name.tokenKind { references.insert(name.text) }
                        pending.append(contentsOf: reference.prefixElements.compactMap { $0.arguments.map(Syntax.init) })
                    } else if let name = reference.name, case .identifier = name.tokenKind {
                        references.insert(name.text)
                    }
                } else {
                    pending.append(contentsOf: node.children(viewMode: .sourceAccurate))
                }
            }
            return references
        }
    }
}
