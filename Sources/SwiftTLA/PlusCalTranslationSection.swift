package struct PlusCalInitialSelectionNames: Sendable {
    let initial: String
    let specification: String
}

/// The text between `\* BEGIN TRANSLATION` and `\* END TRANSLATION` in an exported PlusCal file.
///
/// It is our translation of the algorithm: the formal module that the compiler rendered for the same
/// program, without the declarations that the PlusCal file states outside the translation. Those are the
/// constants, assumptions and definitions before the algorithm, and the properties after it. The official
/// translator replaces this text with its own translation, so the two can be checked against each other.
enum PlusCalTranslationSection {
    struct SpecificationSelection {
        let original: String
        let profile: String
    }

    struct InitialSelection {
        let names: PlusCalInitialSelectionNames
        let specification: String
        let ordinaryPredicates: [String]
    }

    /// Splits the module between the translation and the declarations after it.
    ///
    /// A declaration after the translation that the translation itself uses (an initial-state predicate,
    /// for one) stays in the translation, since TLA+ has no forward references.
    /// - Parameters:
    ///   - module: the rendered formal module of the program.
    ///   - before: the declarations that the PlusCal file states outside the translation and the translation never uses.
    ///   - after: the declarations that the PlusCal file states after the translation.
    static func split(
        module: String, before: [String], after: [String],
        selecting specification: SpecificationSelection? = nil,
        initialSelection: InitialSelection? = nil) throws -> (translation: [String], after: [String]) {
        var body = declarations(in: moduleBody(module))
        if let specification {
            guard let baseline = body.firstIndex(where: { definedName($0) == specification.original }),
                  let profile = body.firstIndex(where: { definedName($0) == specification.profile }), baseline != profile else {
                throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                    path: "plusCal.fairnessProfile", expected: "distinct base and selected specification definitions",
                    actual: "missing definition for \(specification.original) or \(specification.profile)",
                    nextSafeAction: "Compile the PlusCal export from the model with the selected fairness profile.")
            }
            // The profile is already encoded in the PlusCal labels. The translator replaces the
            // embedded translation and writes its selected behavior under this same name.
            body[baseline] = "Spec" + String(body[profile].dropFirst(specification.profile.count))
            body.remove(at: profile)
        }
        var after = after
        if let selection = initialSelection {
            let specificationName = specification == nil ? selection.specification : "Spec"
            guard let initial = body.firstIndex(where: { definedName($0) == "Init" }),
                  let spec = body.first(where: { definedName($0) == specificationName }) else {
                throw invalidInitialSelection()
            }
            var selectedSpec = spec.split(separator: "\n").map(String.init)
            guard selectedSpec.count > 1, selectedSpec[1] == "  /\\ Init" else { throw invalidInitialSelection() }
            selectedSpec[0] = "\(selection.names.specification) =="
            selectedSpec[1] = "  /\\ \(selection.names.initial)"
            // These declarations must survive replacement of the compiler's translation. The
            // selected predicate follows its authored invariant, which remains outside as well.
            after.append(selection.names.initial + String(body[initial].dropFirst("Init".count)))
            after.append(selectedSpec.joined(separator: "\n"))
            let predicates = selection.ordinaryPredicates
            switch predicates.count {
            case 0: body[initial] = "Init == TRUE"
            case 1: body[initial] = "Init == \(predicates[0])"
            default: body[initial] = (["Init =="] + predicates.map { "  /\\ \($0)" }).joined(separator: "\n")
            }
        }
        while true {
            let translation = lines(body: body, outside: before + after)
            let used = identifiers(in: translation)
            let referenced = after.filter { declaration in definedName(declaration).map(used.contains) ?? false }
            guard !referenced.isEmpty else { return (translation, after) }
            after.removeAll(where: referenced.contains)
        }
    }

    private static func invalidInitialSelection() -> CompilationDiagnostic {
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
    private static func lines(body: [String], outside: [String]) -> [String] {
        let outsideText = Set(outside.flatMap(declarations))
        let outsideNames = Set(outside.flatMap(declarations).compactMap(definedName))
        let kept = body.filter { declaration in
            !outsideText.contains(declaration) && !(definedName(declaration).map(outsideNames.contains) ?? false)
        }
        var lines: [String] = []
        for declaration in kept {
            if !lines.isEmpty { lines.append("") }
            lines += declaration.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        }
        return lines
    }

    /// The lines after the `EXTENDS` line and before the closing `====`.
    private static func moduleBody(_ module: String) -> [String] {
        var lines = module.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if let end = lines.lastIndex(of: "====") { lines.removeSubrange(end...) }
        if let extends = lines.firstIndex(where: { $0.hasPrefix("EXTENDS ") }) {
            lines.removeSubrange(...extends)
        }
        return lines
    }

    private static func declarations(_ text: String) -> [String] {
        declarations(in: text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
    }

    /// One declaration is a line that starts in the first column, with the indented lines that continue it.
    private static func declarations(in lines: [String]) -> [String] {
        var result: [[String]] = []
        for line in lines where !line.allSatisfy(\.isWhitespace) {
            if line.first?.isWhitespace == true, !result.isEmpty {
                result[result.count - 1].append(line)
            } else {
                result.append([line])
            }
        }
        return result.map { $0.joined(separator: "\n") }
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
