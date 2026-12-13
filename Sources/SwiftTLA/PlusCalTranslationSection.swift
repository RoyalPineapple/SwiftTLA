import PlusCalSyntax
import TLAPlusSyntax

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
        var body = body.filter { !$0.text.isEmpty }
        if let specification {
            guard let baseline = body.firstIndex(where: { definedName(in: $0) == specification.original }),
                  let profile = body.firstIndex(where: { definedName(in: $0) == specification.profile }), baseline != profile,
                  let definition = definitions.first(where: { $0.name == specification.profile }) else {
                throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                    path: "plusCal.fairnessProfile", expected: "distinct base and selected specification definitions",
                    actual: "missing definition for \(specification.original) or \(specification.profile)",
                    nextSafeAction: "Compile the PlusCal export from the model with the selected fairness profile.")
            }
            // The profile is already encoded in the PlusCal labels. The translator replaces the
            // embedded translation and writes its selected behavior under this same name.
            body[baseline] = try definition.source(named: "Spec")
            body.remove(at: profile)
        }
        var after = after
        if let selection = initialSelection {
            let specificationName = specification?.profile ?? selection.specification
            guard let initial = body.firstIndex(where: { definedName(in: $0) == "Init" }),
                  let definition = definitions.first(where: { $0.name == specificationName }) else {
                throw invalidInitialSelection()
            }
            // These declarations must survive replacement of the compiler's translation. The
            // selected predicate follows its authored invariant, which remains outside as well.
            after.append(try RenderedSpecificationDefinition.initialization(named: selection.names.initial,
                predicates: selection.selectedPredicates).text)
            after.append(try definition.source(named: selection.names.specification, startingWith: selection.names.initial).text)
            body[initial] = try RenderedSpecificationDefinition.initialization(predicates: selection.ordinaryPredicates)
        }
        while true {
            let translation = lines(body: body, outside: before + after)
            let used = identifiers(in: translation.map(\.text))
            let referenced = after.filter { declaration in definedName(declaration).map(used.contains) ?? false }
            guard !referenced.isEmpty else { return (translation, after) }
            after.removeAll(where: referenced.contains)
        }
    }

    static func invalidInitialSelection() -> CompilationDiagnostic {
        .init(code: .compilationIdentityMismatch, stage: .rendering, path: "plusCal.initialStates",
            expected: "the compiled Init and its specification", actual: "missing selected initialization",
            nextSafeAction: "Compile the PlusCal export from the model with the selected initial predicate.")
    }

    private static func identifiers(in lines: [String]) -> Set<String> {
        var result: Set<String> = []
        for line in lines {
            for word in line.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_") }) {
                result.insert(String(word))
            }
        }
        return result
    }

    /// - Parameters:
    ///   - body: the rendered declarations of the formal module.
    ///   - outside: the declarations that the PlusCal file states before or after the translation.
    private static func lines(body: [Section], outside: [String]) -> [Section] {
        let outsideText = Set(outside)
        let outsideNames = Set(outside.compactMap(definedName))
        let kept = body.filter { section in
            !(definedName(in: section).map(outsideNames.contains) ?? false) && !outsideText.contains(section.text)
        }
        var lines: [Section] = []
        for declaration in kept {
            if !lines.isEmpty { lines.append(.rendered("")) }
            lines.append(declaration)
        }
        return lines
    }

    private static func definedName(in section: Section) -> String? {
        switch section {
        case .syntax(let declarations):
            switch declarations.first {
            case .definition(let definition)?: return definition.nameToken.text
            case .instance(let instance)?: return instance.nameToken.text
            default: return nil
            }
        case .rendered(let legacy):
            return definedName(legacy)
        case .syntaxFragment, .trivia:
            return nil
        }
    }

    /// The operator that a declaration defines: the identifier before its parameters and `==`.
    private static func definedName(_ declaration: String) -> String? {
        let head = declaration.prefix { $0 != "\n" }
        guard let definition = head.range(of: " ==") else { return nil }
        let name = head[..<definition.lowerBound].prefix { $0 != "(" }
        guard let first = name.first, first.isLetter || first == "_",
              name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return nil }
        return String(name)
    }
}
