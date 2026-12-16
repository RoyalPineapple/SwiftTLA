import SwiftSyntax
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLACompilerSupport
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

    static func expansion(
        of node: AttributeSyntax, attachedTo original: some DeclGroupSyntax,
        providingAttributesFor member: some DeclSyntaxProtocol, in _: some MacroExpansionContext
    ) throws -> [AttributeSyntax] {
        guard let declaration = try? AuthoredSwiftSource.complete(original) else { return [] }
        return try expandMemberAttributes(of: node, attachedTo: declaration, providingAttributesFor: member)
    }

    static func expansion(
        of _: AttributeSyntax, attachedTo original: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol, conformingTo protocols: [TypeSyntax],
        in _: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        guard !protocols.isEmpty, let declaration = try? AuthoredSwiftSource.complete(original) else { return [] }
        return try expandModelExtensions(attachedTo: declaration, providingExtensionsOf: type)
    }
}
