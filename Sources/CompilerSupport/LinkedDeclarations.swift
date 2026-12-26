import SwiftSyntax
import SwiftTLA

/// What a model plugin links, read once from its linked list (`ModelExpansion.linked`): the formal modules a model
/// imports by Swift name, and the shared declarations (`@TLAShared`) its types may name.
package struct LinkedDeclarations: Sendable {
    private struct SharedSource: Sendable {
        let type: any TLALinked.Type
        let text: String
    }

    package enum FormalModule: Sendable {
        case declaration(TLASpec)
        case ambiguous([String])
    }

    package let modules: [String: FormalModule]
    package enum LibrarySource: Sendable {
        case declaration(String, formalModule: TLASpec?)
        case ambiguous([String])
    }

    package let librarySources: [String: LibrarySource]
    /// Keep every distinct declaration even when the Swift names or sources coincide.
    private let sharedSources: [String: [ObjectIdentifier: SharedSource]]

    /// `@TLAShared` declarations read from source rather than linked as compiled types, by Swift name: the shared types
    /// of the engine models that swifttla-generate is expanding, which the runtime it was built with may not have yet.
    /// During engine regeneration the source is authoritative. The generator links the previous
    /// runtime, whose copy of this declaration may still have the old fields.
    @TaskLocal package static var sourceSharedDeclarations: [String: String] = [:]

    /// The identity of a declaration linked from source.
    private enum SourceDeclaration: TLALinked {
        static var tlaSwiftName: String { "" }
        static var tlaLinkage: TLALinkage { .source("") }
    }

    /// The source of each `@TLAShared` declaration with one candidate, for the gate's declaration read
    /// (`Gate.linkedShared`).
    package var sharedSourceTexts: [String] {
        sharedSources.keys.sorted().compactMap { name in
            sharedSources[name].flatMap { $0.count == 1 ? $0.values.first?.text : nil }
        }
    }

    package init(_ linked: [any TLALinked.Type]) {
        var modules: [String: [ObjectIdentifier: (type: any TLALinked.Type, module: TLASpec)]] = [:]
        var libraries: [String: [ObjectIdentifier: SharedSource]] = [:]
        var sharedSources: [String: [ObjectIdentifier: SharedSource]] = [:]
        for entry in linked {
            switch entry.tlaLinkage {
            case .formalModule(let module):
                let name = entry.tlaSwiftName
                let identity = ObjectIdentifier(entry)
                if modules[name]?[identity] == nil {
                    modules[name, default: [:]][identity] = (entry, module)
                }
            case .librarySource(let source):
                libraries[entry.tlaSwiftName, default: [:]][ObjectIdentifier(entry)] =
                    SharedSource(type: entry, text: source)
            case .source(let source):
                sharedSources[entry.tlaSwiftName, default: [:]][ObjectIdentifier(entry)] =
                    SharedSource(type: entry, text: source)
            }
        }
        self.modules = modules.mapValues { candidates in
            if candidates.count == 1, let declaration = candidates.values.first {
                return .declaration(declaration.module)
            }
            return .ambiguous(candidates.values.map { Self.displayName(of: $0.type) }.sorted())
        }
        self.librarySources = libraries.mapValues { candidates in
            if candidates.count == 1, let declaration = candidates.values.first {
                return .declaration(declaration.text, formalModule: (declaration.type as? any TLAFormalLibrary.Type)?.module)
            }
            return .ambiguous(candidates.values.map { Self.displayName(of: $0.type) }.sorted())
        }
        for (name, text) in Self.sourceSharedDeclarations {
            sharedSources[name] = [ObjectIdentifier(SourceDeclaration.self): SharedSource(type: SourceDeclaration.self, text: text)]
        }
        self.sharedSources = sharedSources
    }

    /// The shared declarations `declaration` names as a type, directly or through another shared declaration, in name
    /// order. A model that names none sees none, so linking a type changes nothing for the models that do not use it.
    /// Only a type position links a declaration (`FormalSet<Node>`, `var cache: [Node: CacheState]`): a local value
    /// with the same name, as `let Node = config.nodes`, does not.
    package func sharedDeclarations(
        namedIn declaration: some DeclGroupSyntax, typeParameters: [String], actionNamespace: String?
    ) throws -> [DeclSyntax] {
        guard !sharedSources.isEmpty else { return [] }
        let localNames = Self.localTypeNames(in: declaration.memberBlock.members).union(typeParameters)
        let action = declaration.memberBlock.members.compactMap { $0.decl.as(EnumDeclSyntax.self) }
            .first { $0.name.sourceIdentifierName == actionNamespace }
        let actionNames = action.map { Self.localTypeNames(in: $0.memberBlock.members) } ?? []
        let uses = Self.typeNames(in: Syntax(declaration)).filter { use in
            let name = use.sourceIdentifierName
            guard !localNames.contains(name), sharedSources[name] != nil else { return false }
            if let action, actionNames.contains(name) {
                return use.position < action.position || use.position >= action.endPosition
            }
            return true
        }
        var reached: [String: DeclSyntax] = [:]
        var pending = uses.reversed().map { (name: $0.sourceIdentifierName, use: $0, owner: String?.none) }
        while let (name, use, owner) = pending.popLast() {
            guard reached[name] == nil, let candidates = sharedSources[name] else { continue }
            guard candidates.count == 1, let candidate = candidates.values.first else {
                let names = candidates.values.map { Self.displayName(of: $0.type) }.sorted().joined(separator: ", ")
                let dependency = owner.map { " It is referenced by linked type '\($0)'." } ?? ""
                throw SourceParseDiagnostic(
                    message: "Ambiguous linked Swift type '\(name)'.\(dependency)", source: use,
                    expected: "one linked declaration named '\(name)'", actual: names,
                    nextSafeAction: "Link only the intended declaration or give the shared types distinct Swift names."
                )
            }
            let parsed: DeclSyntax
            do {
                let file = try AuthoredSwiftSource.parse(candidate.text)
                guard file.statements.count == 1, let declaration = file.statements.first?.item.as(DeclSyntax.self) else {
                    throw AuthoredSwiftSource.Error.malformed
                }
                parsed = declaration
            } catch {
                throw SourceParseDiagnostic(message: "Invalid linked Swift type '\(name)'. \(error)", source: use)
            }
            reached[name] = parsed
            pending += Self.typeNames(in: Syntax(parsed)).reversed().map {
                (name: $0.sourceIdentifierName, use: use, owner: Optional(name))
            }
        }
        return reached.keys.sorted().compactMap { reached[$0] }
    }

    private static func displayName(of type: any TLALinked.Type) -> String {
        String(reflecting: type).split(separator: ".")
            .filter { !$0.hasPrefix("(unknown context at ") }.joined(separator: ".")
    }

    private static func localTypeNames(in members: MemberBlockItemListSyntax) -> Set<String> {
        Set(members.compactMap { member in
            let name = member.decl.as(StructDeclSyntax.self)?.name
                ?? member.decl.as(EnumDeclSyntax.self)?.name
                ?? member.decl.as(TypeAliasDeclSyntax.self)?.name
            return name?.sourceIdentifierName
        })
    }

    private static func typeNames(in syntax: Syntax) -> [TokenSyntax] {
        let finder = TypeNameFinder(viewMode: .sourceAccurate)
        finder.walk(syntax)
        return finder.names
    }
}

private final class TypeNameFinder: SyntaxVisitor {
    var names: [TokenSyntax] = []

    override func visit(_ node: IdentifierTypeSyntax) -> SyntaxVisitorContinueKind {
        names.append(node.name)
        return .visitChildren
    }
}
