import TLAPlusBasicFormat
import TLAPlusParser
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
        /// Declarations, one per line.
        case syntax([DeclSyntax])
        case syntaxFragment(prefix: String, node: Syntax)
        /// Comment lines or a blank line.
        case trivia(String)
        case rendered(String)

        var text: String {
            switch self {
            case .syntax(let declarations): declarations.map(\.description).joined(separator: "\n")
            case .syntaxFragment(let prefix, let node): prefix + node.description
            case .trivia(let text), .rendered(let text): text
            }
        }

        static let blank = Section.trivia("")

        // Library equality uses tree identity. Two independent compilations
        // allocating the same declarations must still produce equal modules.
        static func == (lhs: Self, rhs: Self) -> Bool {
            switch (lhs, rhs) {
            case (.syntax, .syntax), (.syntaxFragment, .syntaxFragment), (.trivia, .trivia), (.rendered, .rendered):
                lhs.text == rhs.text
            default: false
            }
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(text)
        }

        var containsStringEncoding: Bool { text.contains(FormalStringEncoding.prefix) }
    }

    private var content: [Section]
    private var declarations: Declarations?

    /// The compiler selects symbols and their order. The formal file and the PlusCal
    /// translation consume the same declaration group, without scanning a module.
    struct Declarations: Sendable, Hashable {
        let wire: Section?
        let constants: [String]
        let assumptions: [TLARecord.Field]
        let symmetry: [Section]
        let variables: [String]

        var sections: [Section] {
            var result = wire.map { [$0, .blank] } ?? [.blank]
            if !constants.isEmpty {
                result.append(TLAModuleSource.nameSection(.constants, constants))
                for field in assumptions {
                    if TLAModuleSource.syntaxIdentifier(field.name) != nil, field.value.expressionSyntax != nil,
                       let assumption = try? DeclSyntax(validating: DeclSyntax(stringLiteral: "ASSUME \(field.name) = \(field.value)")) {
                        result.append(.syntax([assumption]))
                    } else {
                        // Outside the syntax library's identifier or literal constructors.
                        result.append(.rendered("ASSUME \(field.name) = \(field.value)"))
                    }
                }
                result.append(.blank)
            }
            if !symmetry.isEmpty { result += symmetry + [.blank] }
            if !variables.isEmpty { result += [TLAModuleSource.nameSection(.variables, variables), .blank] }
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
    package func appending(_ definitions: [String]) throws -> Self {
        appending(sections: try definitions.map { $0.isEmpty ? .blank : try .parsed($0) })
    }

    func appending(sections: [Section]) -> Self {
        var result = self
        result.content += sections
        return result
    }

    func containsInstance(_ section: Section) -> Bool {
        content.contains(section)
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

    /// Every section of the module, in order, after the `MODULE` line.
    private var sections: [Section] {
        let body = bodySections
        let importSection = imports.isEmpty ? [] : [Self.nameSection(.imports, imports)]
        let encodesStrings = [name, imports.joined(separator: ", ")].contains { $0.contains(FormalStringEncoding.prefix) }
            || headerComments.contains { $0.contains(FormalStringEncoding.prefix) } || body.contains(where: \.containsStringEncoding)
        let headers = headerComments + (encodesStrings ? [FormalStringEncoding.declaration] : [])
        return headers.map(Section.trivia) + importSection + body
    }

    /// The module as one syntax tree, or nil while a section is still text outside the syntax library:
    /// PlusCal, a configured Int64 checking view, or a name the identifier grammar rejects.
    ///
    /// The frame, comments and blank lines are parsed with one placeholder per declaration, and each
    /// placeholder is then replaced by its declaration tree, so the parser never reads a declaration again.
    package var syntax: SourceFileSyntax? {
        var skeleton: [String] = [moduleLine]
        var declarations: [DeclSyntax] = []
        for section in sections {
            switch section {
            case .syntax(let nodes):
                for node in nodes {
                    skeleton.append(ModuleDeclarationFiller.placeholder(declarations.count))
                    declarations.append(node)
                }
            case .trivia(let text):
                skeleton.append(text)
            case .rendered(let text):
                // Names outside the identifier grammar, PlusCal and checking views are still text.
                skeleton.append(text)
            case .syntaxFragment:
                return nil
            }
        }
        let frame = Parser.parse(source: skeleton.joined(separator: "\n") + "\n====\n")
        guard !frame.hasError else { return nil }
        let filler = ModuleDeclarationFiller(declarations)
        guard let file = filler.rewrite(frame).as(SourceFileSyntax.self), filler.filled == declarations.count else { return nil }
        return file
    }

    package var text: String {
        let text = syntax?.formatted().description
            ?? ([moduleLine] + sections.map(\.text)).joined(separator: "\n") + "\n====\n"
        return text
    }

    package var declaresConfiguredInt64: Bool { headerComments.contains(ConfiguredInt64.declaration) }

    /// The module with its configured Int64 operations read as mathematical integers.
    package func checkingView() throws -> Self {
        guard declaresConfiguredInt64 else { return self }
        guard headerComments == [ConfiguredInt64.declaration] else { throw ConfiguredInt64.invalidCheckingView() }
        let header = moduleLine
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

    private var moduleLine: String { "---- MODULE \(name) ----" }

    static func localInstance(_ alias: String, of module: String) -> String {
        "LOCAL \(alias) == INSTANCE \(module)"
    }

    /// The name as an identifier token, when it is an unreserved TLA+ identifier.
    static func syntaxIdentifier(_ spelling: String) -> TokenSyntax? {
        // SANY lexes the built-in constants as names, but a module cannot redefine them.
        guard !["TRUE", "FALSE", "BOOLEAN", "STRING"].contains(spelling) else { return nil }
        return ExprSyntax.reference(spelling)?.as(GeneralIdentifierExprSyntax.self)?.name
    }

    /// The name, when SANY reads it as the name of a module.
    static func syntaxModuleName(_ spelling: String) -> String? {
        let header = Parser.parse(source: "---- MODULE \(spelling) ----\n====\n")
        return !header.hasError && header.module.header.name.text == spelling ? spelling : nil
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
            return .syntax([declaration])
        }
        // This is the existing spelling boundary for empty lists and opaque names.
        return .rendered(kind.rawValue + names.map { " " + $0 }.joined(separator: ","))
    }

    private static func nameDeclaration(_ kind: NameList, _ names: [String]) -> DeclSyntax? {
        guard !names.isEmpty, kind != .imports else { return nil }
        guard names.allSatisfy({ syntaxIdentifier($0) != nil }) else { return nil }
        return try? DeclSyntax(validating: DeclSyntax(stringLiteral: "\(kind.rawValue) \(names.joined(separator: ", "))"))
    }
}

/// Replaces each placeholder unit of a module frame with its declaration tree.
private final class ModuleDeclarationFiller: SyntaxRewriter {
    let declarations: [DeclSyntax]
    var filled = 0

    static func placeholder(_ index: Int) -> String { "__SwiftTLADeclaration\(index) == 0" }

    init(_ declarations: [DeclSyntax]) {
        self.declarations = declarations
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: UnitListSyntax) -> UnitListSyntax {
        UnitListSyntax(node.map { unit in
            guard filled < declarations.count, unit.trimmedDescription == Self.placeholder(filled) else { return unit }
            let declaration = declarations[filled]
            filled += 1
            return declaration
                .with(\.leadingTrivia, unit.leadingTrivia + declaration.leadingTrivia)
                .with(\.trailingTrivia, declaration.trailingTrivia + unit.trailingTrivia)
        })
    }
}
