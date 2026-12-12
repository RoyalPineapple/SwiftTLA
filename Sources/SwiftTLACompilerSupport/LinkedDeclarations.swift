import SwiftParser
import SwiftSyntax
import SwiftTLA

/// What a model plugin links, read once from its linked list (`ModelExpansion.linked`): the formal modules a model
/// imports by Swift name, and the shared declarations (`@TLAShared`) its types may name.
package struct LinkedDeclarations: Sendable {
    package let modules: [String: TLASpec]
    package let librarySources: [String: String]
    /// Each shared declaration, parsed from the source its macro carried, by Swift name.
    private let sharedSources: [String: String]

    package init(_ linked: [any TLALinked.Type]) {
        var modules: [String: TLASpec] = [:]
        var librarySources: [String: String] = [:]
        var sharedSources: [String: String] = [:]
        for entry in linked {
            switch entry.tlaLinkage {
            case .formalModule(let module):
                if modules[entry.tlaSwiftName] == nil { modules[entry.tlaSwiftName] = module }
            case .librarySource(let source):
                if librarySources[entry.tlaSwiftName] == nil { librarySources[entry.tlaSwiftName] = source }
            case .source(let source):
                if sharedSources[entry.tlaSwiftName] == nil { sharedSources[entry.tlaSwiftName] = source }
            }
        }
        self.modules = modules
        self.librarySources = librarySources
        self.sharedSources = sharedSources
    }

    /// The shared declarations `declaration` names as a type, directly or through another shared declaration, in name
    /// order. A model that names none sees none, so linking a type changes nothing for the models that do not use it.
    /// Only a type position links a declaration (`FormalSet<Node>`, `var cache: [Node: CacheState]`): a local value
    /// with the same name, as `let Node = config.nodes`, does not.
    package func sharedDeclarations(namedIn declaration: some SyntaxProtocol) -> [DeclSyntax] {
        guard !sharedSources.isEmpty else { return [] }
        var reached: [String: DeclSyntax] = [:]
        var pending = Self.typeNames(in: Syntax(declaration)).filter { sharedSources[$0] != nil }
        while let name = pending.popLast() {
            guard reached[name] == nil, let source = sharedSources[name],
                  let parsed = Parser.parse(source: source).statements.first?.item.as(DeclSyntax.self) else { continue }
            reached[name] = parsed
            pending += Self.typeNames(in: Syntax(parsed)).filter { sharedSources[$0] != nil && reached[$0] == nil }
        }
        return reached.keys.sorted().compactMap { reached[$0] }
    }

    private static func typeNames(in syntax: Syntax) -> [String] {
        let finder = TypeNameFinder(viewMode: .sourceAccurate)
        finder.walk(syntax)
        return finder.names
    }
}

private final class TypeNameFinder: SyntaxVisitor {
    var names: [String] = []

    override func visit(_ node: IdentifierTypeSyntax) -> SyntaxVisitorContinueKind {
        names.append(node.name.sourceIdentifierName)
        return .visitChildren
    }
}
