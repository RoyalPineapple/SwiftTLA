import SwiftParser
import SwiftSyntax
import SwiftTLA

/// What a model plugin links, read once from its linked list (`ModelExpansion.linked`): the formal modules a model
/// imports by Swift name, and the shared declarations (`@TLAShared`) its types may name.
package struct LinkedDeclarations: Sendable {
    package let modules: [String: TLASpec]
    /// Each shared declaration, parsed from the source its macro carried, by Swift name.
    private let sharedSources: [String: String]

    package init(_ linked: [any TLALinked.Type]) {
        var modules: [String: TLASpec] = [:]
        var sharedSources: [String: String] = [:]
        for entry in linked {
            switch entry.tlaLinkage {
            case .formalModule(let module):
                if modules[entry.tlaSwiftName] == nil { modules[entry.tlaSwiftName] = module }
            case .source(let source):
                if sharedSources[entry.tlaSwiftName] == nil { sharedSources[entry.tlaSwiftName] = source }
            }
        }
        self.modules = modules
        self.sharedSources = sharedSources
    }

    /// The shared declarations `declaration` names, directly or through another shared declaration, in name order.
    /// A model that names none sees none, so linking a type changes nothing for the models that do not use it.
    package func sharedDeclarations(namedIn declaration: some SyntaxProtocol) -> [DeclSyntax] {
        guard !sharedSources.isEmpty else { return [] }
        var reached: [String: DeclSyntax] = [:]
        var pending = Self.identifiers(in: Syntax(declaration)).filter { sharedSources[$0] != nil }
        while let name = pending.popLast() {
            guard reached[name] == nil, let source = sharedSources[name],
                  let parsed = Parser.parse(source: source).statements.first?.item.as(DeclSyntax.self) else { continue }
            reached[name] = parsed
            pending += Self.identifiers(in: Syntax(parsed)).filter { sharedSources[$0] != nil && reached[$0] == nil }
        }
        return reached.keys.sorted().compactMap { reached[$0] }
    }

    private static func identifiers(in syntax: Syntax) -> [String] {
        syntax.tokens(viewMode: .sourceAccurate).compactMap {
            if case .identifier = $0.tokenKind { return $0.sourceIdentifierName }
            return nil
        }
    }
}
