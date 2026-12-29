import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLACompiler
import SwiftTLACompilerSupport
import SwiftTLA

extension ModelExpansion {
    /// Hash the members already being emitted. Only a directly executed
    /// dependency belongs here. A linked service supplies its checked behavior.
    static func identified(_ members: [DeclSyntax], model: StructDeclSyntax, system: WiredSystemSyntax.System?,
                           links: LinkedDeclarations, declarations: [DeclSyntax] = [], effects: String? = nil,
                           dependencies: [String: String]) -> [DeclSyntax] {
        // A macro has no reliable view of the client's custom conditions or
        // the implementations supplied for generic parameters.
        guard model.genericParameterClause == nil,
              !model.tokens(viewMode: .sourceAccurate).contains(where: { $0.tokenKind == .poundIf }) else { return members }
        var inputs = dependencies
        if system != nil {
            // Handlers and member-using actions are absent from the lowered own
            // view. Account for the target's Swift helper environment here. A
            // linked machine is never a helper or a shared value declaration.
            let current = links.target?.byName ?? [:]
            for (name, declaration) in current {
                switch declaration {
                case .value(let type): inputs["plugin:" + name] = type.trimmedDescription
                case .library(let library): inputs["plugin:" + name] = library.trimmedDescription
                }
            }
            for item in TLAStandardLibrary.linked where current[item.tlaSwiftName] == nil {
                let key = "plugin:" + item.tlaSwiftName
                switch item.tlaLinkage {
                case .librarySource(let source):
                    if let previous = inputs[key], previous != source { return members }
                    inputs[key] = source
                case .formalModule: continue
                }
            }
        }
        let local = GeneratedSwiftDigest.hash(type: model.name.text, declaration: model, members: declarations + members, dependencies: inputs)
        let children = (system?.members ?? []).filter { !$0.isLinked }.map { $0.typeName + ".self" }
        let build = effects.map { "_build + \":\" + \($0)._swiftTLAOutputDigest" } ?? "_build"
        let witness: DeclSyntax = """
            @_documentation(visibility: internal)
            public static var _swiftTLAGeneratedSwift: (
                digest: SwiftTLA.TLAValue.StringLiteralType, build: SwiftTLA.TLAValue.StringLiteralType, owned: [Any.Type])? {
                #if DEBUG
                let _build = "debug"
                #else
                let _build = "release"
                #endif
                return (\(literal: local), \(raw: build), [\(raw: children.joined(separator: ", "))])
            }
            """
        return members + [witness]
    }
}
