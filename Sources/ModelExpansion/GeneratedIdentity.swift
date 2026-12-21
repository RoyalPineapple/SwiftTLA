import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLACompiler

extension ModelExpansion {
    /// Hash the members already being emitted. Only a directly executed
    /// dependency belongs here. A linked service supplies its checked behavior.
    static func identified(_ members: [DeclSyntax], model: StructDeclSyntax, system: WiredSystemSyntax.System?,
                           declarations: [DeclSyntax] = [], dependencies: [String: String]) -> [DeclSyntax] {
        let local = GeneratedSwiftDigest.hash(type: model.name.text, declaration: model, members: declarations + members, dependencies: dependencies)
        let children = (system?.members ?? []).filter { !$0.isLinked }.map { $0.typeName + ".self" }
        let witness: DeclSyntax = """
            @_documentation(visibility: internal)
            public static var _swiftTLAGeneratedSwift: (digest: Swift.String, build: Swift.String, owned: [Any.Type])? {
                #if DEBUG
                let _build = "debug"
                #else
                let _build = "release"
                #endif
                return (\(literal: local), _build, [\(raw: children.joined(separator: ", "))])
            }
            """
        return members + [witness]
    }
}
