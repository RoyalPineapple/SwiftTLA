import TLAPlusSyntax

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
        case rendered(String)

        var text: String {
            switch self {
            case .syntax(let declarations): declarations.description
            case .syntaxFragment(let prefix, let node): prefix + node.description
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
    }

    private var content: [Section]
    private var declarations: Declarations?

    /// The compiler selects symbols and their order. The formal file and the PlusCal
    /// translation consume the same declaration group, without scanning a module.
    struct Declarations: Sendable, Hashable {
        let wire: String?
        let constants: [String]
        let assumptions: [TLARecord.Field]
        let symmetry: [String]
        let variables: [String]

        var lines: [String] {
            var result = wire.map { [$0, ""] } ?? [""]
            if !constants.isEmpty {
                result.append(TLAModuleSource.names(.constants, constants))
                for field in assumptions {
                    if let id = try? IdentifierSyntax(validating: field.name),
                       let value = field.value.expressionSyntax, value.expressionKind != .prefix(.negative) {
                        let equality = ExprSyntax.equal(.reference(id), value)
                        result.append(DeclListSyntax([.assumption(.init(statement: equality))]).description)
                    } else {
                        result.append("ASSUME \(field.name) = \(field.value)")
                    }
                }
                result.append("")
            }
            if !symmetry.isEmpty { result += symmetry + [""] }
            if !variables.isEmpty { result += [TLAModuleSource.names(.variables, variables), ""] }
            return result
        }
    }

    package private(set) var variableNames: [String] = []
    var body: [String] { (declarations?.lines ?? []) + content.map(\.text) }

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
        var result = self
        result.content += definitions.map(Section.rendered)
        return result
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
        guard let identifier = try? IdentifierSyntax(validating: name) else { return nil }
        let declaration = Self.nameDeclaration(.imports, imports)
        return try? ModuleSyntax(name: identifier, declarations: DeclListSyntax(declaration.map { [$0] } ?? []))
    }

    package var text: String {
        let frame = frameSyntax
        let header = [moduleLine(in: frame)] + headerComments
        let importLines = imports.isEmpty ? [] : [frame?.extendsDeclaration?.trimmedDescription ?? Self.names(.imports, imports)]
        let declarations = importLines + body
        let encodesStrings = (header + declarations).contains { $0.contains(FormalStringEncoding.prefix) }
        let lines = header + (encodesStrings ? [FormalStringEncoding.declaration] : []) + declarations
        let terminator = frame.map { $0.terminator.description + ($0.endOfFileToken?.description ?? "") } ?? "\n====\n"
        return lines.joined(separator: "\n") + terminator
    }

    package var declaresConfiguredInt64: Bool { headerComments.contains(ConfiguredInt64.declaration) }

    /// The module with its configured Int64 operations read as mathematical integers.
    package func checkingView() throws -> Self {
        guard declaresConfiguredInt64 else { return self }
        guard headerComments == [ConfiguredInt64.declaration] else { throw ConfiguredInt64.invalidCheckingView() }
        let header = moduleLine(in: frameSyntax)
        let terminator = "\n====\n"
        let view = try ConfiguredInt64.checkingModuleView(([header] + headerComments + body).joined(separator: "\n") + terminator)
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
        guard let instance = try? InstanceDeclSyntax(alias, module: IdentifierSyntax(validating: module),
            substitutions: []) else {
            // The public checking-view reader also handles externally supplied prefixes.
            return "LOCAL \(alias) == INSTANCE \(module)"
        }
        return DeclListSyntax([.local(.instance(instance))]).description
    }

    enum NameList: String {
        case imports = "EXTENDS"
        case constants = "CONSTANTS"
        case variables = "VARIABLES"
    }

    static func names(_ kind: NameList, _ names: [String]) -> String {
        if let declaration = nameDeclaration(kind, names) {
            return DeclListSyntax([declaration]).description
        }
        // The syntax library reserves some existing spellings, including WF_ prefixes.
        var tokens = [TokenSyntax(.keyword, text: kind.rawValue)]
        for (index, name) in names.enumerated() {
            if index > 0 { tokens.append(TokenSyntax(.punctuation, text: ",")) }
            tokens.append(TokenSyntax(.identifier, text: name, leadingTrivia: space))
        }
        return tokens.map(\.description).joined()
    }

    private static func nameDeclaration(_ kind: NameList, _ names: [String]) -> DeclSyntax? {
        guard !names.isEmpty, let identifiers = try? names.map(IdentifierSyntax.init(validating:)) else { return nil }
        return switch kind {
        case .imports: try? .extends(ExtendsDeclSyntax(names: identifiers))
        case .constants: try? .constants(ConstantsDeclSyntax(identifiers))
        case .variables: try? .variables(VariablesDeclSyntax(identifiers))
        }
    }
}
