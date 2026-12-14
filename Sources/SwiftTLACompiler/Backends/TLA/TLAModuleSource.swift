import TLAPlusSyntax
import SwiftTLA

/// The one writer of a module's frame: the `MODULE` line, header comments, `EXTENDS`, the body and the terminator.
///
/// Definitions known only after rendering (configured constant values, linked generated refinements and
/// temporal obligations) are appended through `appending(_:)`. Nothing edits the text after the frame writes it.
package struct TLAModuleSource: Sendable, Hashable {
    package let name: String
    private var headerComments: [String]
    private var imports: [String]
    /// Legacy sections can contain multiline definitions or PlusCal comments. New
    /// declarations stay in the library's syntax tree until the output boundary.
    enum Section: Sendable, Hashable {
        case syntax(DeclListSyntax)
        case syntaxFragment(prefix: String, node: Syntax)
        case trivia(Trivia)
        case rendered(String)

        var text: String {
            switch self {
            case .syntax(let declarations): declarations.description
            case .syntaxFragment(let prefix, let node): prefix + node.description
            case .trivia(let trivia): trivia.description
            case .rendered(let text): text
            }
        }

        // Library equality uses tree identity. Two independent compilations
        // allocating the same declarations must still produce equal modules.
        static func == (lhs: Self, rhs: Self) -> Bool {
            switch (lhs, rhs) {
            case (.syntax(let a), .syntax(let b)):
                sameSyntax(a, b)
            case (.syntaxFragment(let prefixA, let a), .syntaxFragment(let prefixB, let b)):
                prefixA == prefixB && sameSyntax(a, b)
            case (.trivia(let a), .trivia(let b)): a == b
            case (.rendered(let a), .rendered(let b)): a == b
            default: false
            }
        }

        func hash(into hasher: inout Hasher) {
            switch self {
            case .syntax(let declarations):
                Self.hashSyntax(declarations, into: &hasher)
            case .syntaxFragment(let prefix, let node):
                hasher.combine(prefix)
                Self.hashSyntax(node, into: &hasher)
            case .trivia(let trivia): hasher.combine(trivia.description)
            case .rendered(let text): hasher.combine(text)
            }
        }

        private static func sameSyntax<Node: SyntaxProtocol>(_ a: Node, _ b: Node) -> Bool {
            a == b || a.tokens().elementsEqual(b.tokens()) {
                $0.leadingTrivia == $1.leadingTrivia && $0.spelling == $1.spelling
            }
        }

        private static func hashSyntax(_ node: some SyntaxProtocol, into hasher: inout Hasher) {
            for token in node.tokens() {
                hasher.combine(token.leadingTrivia)
                hasher.combine(token.spelling)
            }
        }

        var containsStringEncoding: Bool {
            func contains(_ syntax: some SyntaxProtocol) -> Bool {
                syntax.tokens().contains { token in
                    token.text.contains(FormalStringEncoding.prefix)
                        || String(decoding: token.leadingTrivia, as: UTF8.self).contains(FormalStringEncoding.prefix)
                }
            }
            switch self {
            case .syntax(let list): return contains(list)
            case .syntaxFragment(let prefix, let node):
                return prefix.contains(FormalStringEncoding.prefix) || contains(node)
            case .trivia, .rendered: return text.contains(FormalStringEncoding.prefix)
            }
        }
    }

    private var content: [Section]
    private var declarations: Declarations?

    /// The compiler selects symbols and their order. The formal file and the PlusCal
    /// translation consume the same declaration group, without scanning a module.
    struct Declarations: Sendable, Hashable {
        let wire: Section?
        let constants: [String]
        let assumptions: [TLARecord.Field]
        let symmetry: [String]
        let variables: [String]

        var sections: [Section] {
            var result = wire.map { [$0, .trivia([])] } ?? [.trivia([])]
            if !constants.isEmpty {
                result.append(TLAModuleSource.nameSection(.constants, constants))
                for field in assumptions {
                    if let id = TLAModuleSource.syntaxIdentifier(field.name),
                       let value = field.value.expressionSyntax {
                        let equality = value.expressionKind == .prefix(.negative)
                            ? ExprSyntax.binary(.reference(id), .equal, value, grouping: .byPrecedence)
                            : ExprSyntax.equal(.reference(id), value)
                        result.append(.syntax(DeclListSyntax([.assumption(.init(statement: equality))])))
                    } else {
                        // Outside the syntax library's identifier or literal constructors.
                        result.append(.rendered("ASSUME \(field.name) = \(field.value)"))
                    }
                }
                result.append(.trivia([]))
            }
            if !symmetry.isEmpty { result += symmetry.map(Section.rendered) + [.trivia([])] }
            if !variables.isEmpty { result += [TLAModuleSource.nameSection(.variables, variables), .trivia([])] }
            return result
        }
    }

    package private(set) var variableNames: [String] = []
    var bodySections: [Section] { (declarations?.sections ?? []) + content }
    var body: [String] { bodySections.map(\.text) }

    init(name: String, headerComments: [String], extends: [String], declarations: Declarations, body: [Section]) {
        self.init(name: name, headerComments: headerComments, extends: extends, sections: body)
        self.declarations = declarations
        variableNames = declarations.variables
    }

    package init(name: String, headerComments: [String] = [], extends: [String], body: [String]) {
        self.init(name: name, headerComments: headerComments, extends: extends, sections: body.map(Section.rendered))
    }

    init(name: String, headerComments: [String] = [], extends: [String], sections: [Section]) {
        self.name = name
        self.headerComments = headerComments
        imports = extends
        content = sections
    }

    /// The module with these definitions after its body, before the terminator.
    package func appending(_ definitions: [String]) -> Self {
        appending(sections: definitions.map(Section.rendered))
    }

    func appending(sections: [Section]) -> Self {
        var result = self
        result.content += sections
        return result
    }

    func containsInstance(_ section: Section) -> Bool {
        guard case .syntax(let requested) = section, requested.count == 1,
              case .instance(let instance)? = requested.first else {
            // An instance with a spelling outside the typed grammar stays an opaque section.
            return content.contains(section)
        }
        return content.contains { section in
            guard case .syntax(let declarations) = section else { return false }
            return declarations.contains { declaration in
                guard case .instance(let candidate) = declaration else { return false }
                return candidate.tokens().enumerated().elementsEqual(instance.tokens().enumerated()) { lhs, rhs in
                    lhs.element.spelling == rhs.element.spelling
                        && (lhs.offset == 0 || lhs.element.leadingTrivia == rhs.element.leadingTrivia)
                }
            }
        }
    }

    package func extending(_ module: String) -> Self {
        guard !extends(module) else { return self }
        var result = self
        result.imports.append(module)
        return result
    }

    package func extends(_ module: String) -> Bool {
        imports.contains(module)
    }

    /// The syntax library owns the frame and typed imports. Legacy body sections
    /// stay outside the declaration list and join the frame at the output boundary.
    var frameSyntax: ModuleSyntax? {
        guard let moduleName = Self.syntaxModuleName(name) else { return nil }
        let declaration = Self.nameDeclaration(.imports, imports)
        // A validated name and at most one typed EXTENDS declaration form a complete frame.
        return try! ModuleSyntax(name: moduleName, declarations: DeclListSyntax(declaration.map { [$0] } ?? []))
    }

    package var text: String {
        let body = bodySections
        let importSection = imports.isEmpty ? [] : [Self.nameSection(.imports, imports)]
        let encodesStrings = [name, imports.joined(separator: ", ")].contains { $0.contains(FormalStringEncoding.prefix) }
            || headerComments.contains { $0.contains(FormalStringEncoding.prefix) } || body.contains(where: \.containsStringEncoding)
        let headers = headerComments + (encodesStrings ? [FormalStringEncoding.declaration] : [])
        let sections = headers.map { text -> Section in
            let trivia = Trivia(bytes: Array(text.utf8))
            return trivia.contains { if case .unexpectedBytes = $0 { true } else { false } }
                ? .rendered(text) : .trivia(trivia)
        } + importSection + body
        guard let moduleName = Self.syntaxModuleName(name) else {
            // External module names can arrive as opaque source.
            return (["---- MODULE \(name) ----"] + sections.map(\.text)).joined(separator: "\n") + "\n====\n"
        }
        return Self.serialize(moduleName, sections: sections)
    }

    private static func serialize(_ moduleName: ModuleNameSyntax, sections: [Section]) -> String {
        // The empty frame is assembled from a validated name and the library's delimiters.
        var frame = try! ModuleSyntax(name: moduleName, declarations: DeclListSyntax([]))
        var trivia: Trivia = []
        var boundary = sections.endIndex
        prefix: for (index, section) in sections.enumerated() {
            trivia += .newline
            switch section {
            case .trivia(let sectionTrivia) where !hasOpaqueBytes(sectionTrivia.description):
                trivia += sectionTrivia
            case .rendered(""): break
            case .syntax(let declarations):
                let nodes = declarations.positionedElements
                let acceptsLayout = nodes.enumerated().allSatisfy { index, node in
                    guard let first = node.tokens().first, !hasOpaqueBytes(String(decoding: first.leadingTrivia, as: UTF8.self)),
                          index == 0 || !first.leadingTrivia.isEmpty else { return false }
                    return node.kind != .extendsDeclaration || (frame.declarations.isEmpty && index == 0)
                }
                guard acceptsLayout else {
                    boundary = index
                    break prefix
                }
                for declaration in nodes {
                    // This is a typed declaration at a valid index. The checked
                    // trivia separates it from both the prior token and the terminator.
                    frame = try! frame.inserting(declaration, at: frame.declarations.count, leadingTrivia: trivia)
                    trivia = []
                }
            case .rendered, .syntaxFragment, .trivia:
                // Legacy declaration text and in-progress PlusCal fragments are already source.
                // Keep them verbatim at this boundary, without serializing and reparsing typed nodes.
                boundary = index
                break prefix
            }
        }
        if boundary == sections.endIndex { trivia += .newline }
        let terminator = frame.terminator.withLeadingTrivia(trivia)
        frame = try! ModuleSyntax(openingDashes: frame.openingDashes,
            moduleKeyword: frame.moduleKeyword, nameToken: frame.nameToken, closingDashes: frame.closingDashes,
            declarations: frame.declarations, terminator: terminator, endOfFileToken: frame.endOfFileToken)
        guard boundary != sections.endIndex else { return frame.description }

        let ending = terminator.text + (frame.endOfFileToken?.description ?? "")
        return String(frame.description.dropLast(ending.count))
            + sections[boundary...].map(\.text).joined(separator: "\n") + "\n" + ending
    }

    private static func hasOpaqueBytes(_ source: String) -> Bool {
        Trivia(bytes: Array(source.utf8)).contains { if case .unexpectedBytes = $0 { true } else { false } }
    }

    package var declaresConfiguredInt64: Bool { headerComments.contains(ConfiguredInt64.declaration) }

    /// The module with its configured Int64 operations read as mathematical integers.
    package func checkingView() throws -> Self {
        guard declaresConfiguredInt64 else { return self }
        guard headerComments == [ConfiguredInt64.declaration] else { throw ConfiguredInt64.invalidCheckingView() }
        let header = moduleLine(in: frameSyntax)
        let terminator = "\n====\n"
        let view = try ConfiguredInt64.checkingModuleView(
            ([header] + headerComments + body).joined(separator: "\n") + terminator)
        guard view.hasPrefix(header + "\n"), view.hasSuffix(terminator) else { throw ConfiguredInt64.invalidCheckingView() }
        var result = self
        result.headerComments = []
        result.declarations = nil
        result.content = [.rendered(String(view.dropFirst(header.count + 1).dropLast(terminator.count)))]
        return result
    }

    private static let space = [UInt8(ascii: " ")]

    private func moduleLine(in frame: ModuleSyntax?) -> String {
        guard let frame else { return "---- MODULE \(name) ----" }
        return [frame.openingDashes, frame.moduleKeyword, frame.nameToken, frame.closingDashes]
            .map(\.description).joined()
    }

    static func localInstance(_ alias: String, of module: String) -> String {
        guard let aliasName = syntaxIdentifier(alias), let moduleName = syntaxModuleName(module) else {
            // The checking-view reader also handles externally supplied prefixes.
            return "LOCAL \(alias) == INSTANCE \(module)"
        }
        let instance = try! InstanceDeclSyntax(aliasName.text, module: moduleName, substitutions: [])
        let local = try! LocalDeclSyntax(declaration: .instance(instance))
        return DeclListSyntax([.local(local)]).description
    }

    /// Classifies an incoming spelling before building a declaration. The caller
    /// retains an opaque spelling when the pinned library cannot represent it.
    static func syntaxIdentifier(_ spelling: String) -> IdentifierSyntax? {
        try? IdentifierSyntax(validating: spelling)
    }

    static func syntaxModuleName(_ spelling: String) -> ModuleNameSyntax? {
        try? ModuleNameSyntax(validating: spelling)
    }

    enum NameList: String {
        case imports = "EXTENDS"
        case constants = "CONSTANTS"
        case variables = "VARIABLES"
    }

    static func names(_ kind: NameList, _ names: [String]) -> String {
        nameSection(kind, names).text
    }

    static func nameSection(_ kind: NameList, _ names: [String]) -> Section {
        if let declaration = nameDeclaration(kind, names) {
            return .syntax(DeclListSyntax([declaration]))
        }
        // This is the existing spelling boundary for empty lists and opaque names.
        var tokens = [TokenSyntax(.keyword, text: kind.rawValue)]
        for (index, name) in names.enumerated() {
            if index > 0 { tokens.append(TokenSyntax(.punctuation, text: ",")) }
            tokens.append(TokenSyntax(.identifier, text: name, leadingTrivia: space))
        }
        return .rendered(tokens.map(\.description).joined())
    }

    private static func nameDeclaration(_ kind: NameList, _ names: [String]) -> DeclSyntax? {
        guard !names.isEmpty else { return nil }
        if kind == .imports {
            let modules = names.compactMap(syntaxModuleName)
            guard modules.count == names.count else { return nil }
            return try! .extends(ExtendsDeclSyntax(names: modules))
        }
        let identifiers = names.compactMap(syntaxIdentifier)
        guard identifiers.count == names.count else { return nil }
        // Both constructors accept a nonempty list of validated identifiers.
        return kind == .constants
            ? try! .constants(ConstantsDeclSyntax(identifiers))
            : try! .variables(VariablesDeclSyntax(identifiers))
    }
}
