import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// `@TLALibrary` and `@TLAShared`: the declaration carries its own source text as a static member.
///
/// A macro sees only its own declaration, so this is the one place the declaration's syntax is
/// available. Emitting it as a value lets any code that LINKS this module read it back, including
/// another macro plugin that depends on this module. The text is the declaration's trimmed syntax
/// without trivia, so it is a function of the declaration alone (byte-identical across builds).
public struct SourceCarryingMacro: MemberMacro, ExtensionMacro {
    public static func expansion(
        of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax], in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        var stripped = declaration.with(\.attributes, [])
        stripped = stripped.with(\.modifiers, [])
        let text = stripped.trimmedDescription
        let literal = StringLiteralExprSyntax(content: text)
        return ["public static let _tlaSource: String = \(literal)"]
    }

    public static func expansion(
        of node: AttributeSyntax, attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol, conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        let name = node.attributeName.trimmedDescription == "TLALibrary" ? "TLALibraryDeclaration" : "TLASharedType"
        return [try ExtensionDeclSyntax("extension \(type.trimmed): \(raw: name) {}")]
    }
}
