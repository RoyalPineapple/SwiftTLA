import SwiftSyntax
import SwiftTLA

/// The standard library and declarations from the checked target. These supply the formal modules a model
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

    /// The gate uses folded imports. The formal parser and identity walk use
    /// the same target's original declarations, even on a bootstrap build.
    package struct Target: Sendable {
        package enum Declaration: Sendable {
            case value(DeclSyntax)
            case library(EnumDeclSyntax)
        }
        package var byName: [String: Declaration] = [:]
        package var imports: [DeclSyntax] = []
        package init() {}
    }

    package let target: Target?

    /// The declaration gate sees the same unambiguous authored libraries as the model parser.
    /// The linked text omits its marker, just like TLAStandardLibrary.authoredLibraries.
    package var gateSourceTexts: [String] {
        librarySources.keys.sorted().compactMap { name in
            guard case .declaration(let body, nil)? = librarySources[name] else { return nil }
            return "@TLALibrary " + body
        }
    }

    package init(_ linked: [any TLALinked.Type], target: Target? = nil) {
        var modules: [String: [ObjectIdentifier: (type: any TLALinked.Type, module: TLASpec)]] = [:]
        var libraries: [String: [ObjectIdentifier: SharedSource]] = [:]
        self.target = target
        for entry in linked where target?.byName[entry.tlaSwiftName] == nil {
            let name = entry.tlaSwiftName
            let identity = ObjectIdentifier(entry)
            switch entry.tlaLinkage {
            case .formalModule(let module):
                modules[name, default: [:]][identity] = (entry, module)
            case .librarySource(let source):
                libraries[name, default: [:]][identity] = SharedSource(type: entry, text: source)
            }
        }
        self.modules = modules.mapValues { candidates in
            if candidates.count == 1, let declaration = candidates.values.first {
                return .declaration(declaration.module)
            }
            return .ambiguous(candidates.values.map { Self.displayName(of: $0.type) }.sorted())
        }
        var sources: [String: LibrarySource] = libraries.mapValues { candidates in
            if candidates.count == 1, let declaration = candidates.values.first {
                return .declaration(declaration.text, formalModule: (declaration.type as? any TLAFormalLibrary.Type)?.module)
            }
            return .ambiguous(candidates.values.map { Self.displayName(of: $0.type) }.sorted())
        }
        for (name, declaration) in target?.byName ?? [:] {
            if case .library(let library) = declaration {
                sources[name] = .declaration(library.trimmedDescription, formalModule: nil)
            }
        }
        self.librarySources = sources
    }

    /// The shared declarations `declaration` names as a type, directly or through another shared declaration, in name
    /// order. A model that names none sees none, so linking a type changes nothing for the models that do not use it.
    /// Include type positions and expression references resolved by the gate. A local
    /// value with the same name, as `let Node = config.nodes`, does not link a type.
    package func sharedDeclarations(
        namedIn declaration: some DeclGroupSyntax, typeParameters: [String], actionNamespace: String?,
        fieldTypes: [TokenSyntax] = [], boundValues: Set<String> = []
    ) -> [DeclSyntax] {
        guard let target, !target.byName.isEmpty else { return [] }
        let localNames = Self.localTypeNames(in: declaration.memberBlock.members).union(typeParameters)
        let action = declaration.memberBlock.members.compactMap { $0.decl.as(EnumDeclSyntax.self) }
            .first { $0.name.sourceIdentifierName == actionNamespace }
        let actionNames = action.map { Self.localTypeNames(in: $0.memberBlock.members) } ?? []
        let uses = (Self.typeNames(in: Syntax(declaration)) + fieldTypes).filter { use in
            let name = use.sourceIdentifierName
            guard !localNames.contains(name), case .value? = target.byName[name] else { return false }
            if let action, actionNames.contains(name) {
                return use.position < action.position || use.position >= action.endPosition
            }
            return true
        }
        var reached: [String: DeclSyntax] = [:]
        var pending = uses.map(\.sourceIdentifierName)
        pending.append(contentsOf: boundValues.subtracting(localNames))
        while let name = pending.popLast() {
            guard reached[name] == nil, case .value(let type)? = target.byName[name] else { continue }
            reached[name] = type
            pending += Self.typeNames(in: Syntax(type)).map(\.sourceIdentifierName)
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
