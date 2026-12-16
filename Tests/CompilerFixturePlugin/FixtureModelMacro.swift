import SwiftSyntax
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLAModelExpansion

/// Exercises lowering and execution of historical compiler inputs without registering
/// the expression macro or its model entry point in a shipped plugin.
struct FixtureModelMacro: ModelExpansion {
    static var linked: [any TLALinked.Type] { engineLinkedDeclarations }

    static func expansion(
        of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo _: [TypeSyntax], in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        try expandMembers(of: node, declaration: declaration, includeSurface: false, in: context)
    }
}
