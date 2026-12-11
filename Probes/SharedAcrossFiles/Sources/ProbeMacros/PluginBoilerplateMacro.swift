import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// `@main @TLAModelPlugin(Tally.self, Node.self, ...) struct Plugin {}` fills in a model plugin:
/// the nested model macro type with its linked list, `providingMacros`, and the `CompilerPlugin`
/// conformance. Swift forbids a macro from INTRODUCING a `@main` type, so the author writes that line.
public struct PluginBoilerplateMacro: MemberMacro, ExtensionMacro {
    public static func expansion(
        of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax], in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        let arguments = node.arguments?.as(LabeledExprListSyntax.self).map(Array.init) ?? []
        let sources = arguments.map { "\($0.expression.trimmedDescription.dropLast(5))._tlaSource" }
        return [
            "struct Model: AppModelExpansion { static var linkedSources: [String] { [\(raw: sources.joined(separator: ", "))] } }",
            "let providingMacros: [Macro.Type] = [Model.self]",
            "init() {}",
        ]
    }

    public static func expansion(
        of node: AttributeSyntax, attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol, conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        [try ExtensionDeclSyntax("extension \(type.trimmed): CompilerPlugin {}")]
    }
}
