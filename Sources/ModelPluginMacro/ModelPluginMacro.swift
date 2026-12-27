import SwiftCompilerPlugin
import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// `@main @TLAModelPlugin(A.self, B.self) struct Plugin {}` writes a model plugin: the nested `ModelMacro` with the
/// plugin's linked list (SwiftTLA's standard modules, then the listed declarations), `providingMacros`, and the
/// `CompilerPlugin` conformance. Swift does not let a macro introduce the `@main` type, so the author writes it.
///
/// This expansion only writes syntax. It does not depend on the model compiler, so the macro declaration can sit in
/// `SwiftTLAModelExpansion`, which every model plugin imports.
public struct ModelPluginMacro: MemberMacro, ExtensionMacro {
    public static func expansion(
        of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax], in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        let arguments = node.arguments?.as(LabeledExprListSyntax.self).map(Array.init) ?? []
        var types: [String] = []
        for argument in arguments {
            guard argument.label == nil,
                  let metatype = argument.expression.as(MemberAccessExprSyntax.self),
                  metatype.declName.baseName.text == "self", let base = metatype.base else {
                context.diagnose(Diagnostic(node: Syntax(argument.expression), message: PluginMessage(
                    "Name each linked declaration as `Type.self`.")))
                return []
            }
            types.append(base.trimmedDescription + ".self")
        }
        let listed = types.isEmpty ? "" : " + [\(types.joined(separator: ", "))]"
        return [
            """
            struct ModelMacro: SwiftTLAModelExpansion.ModelExpansion {
                static var linked: [any SwiftTLA.TLALinked.Type] { SwiftTLAModelExpansion.standardLinkedDeclarations\(raw: listed) }
            }
            """,
            "let providingMacros: [any SwiftSyntaxMacros.Macro.Type] = [ModelMacro.self]"
        ]
    }

    public static func expansion(
        of node: AttributeSyntax, attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol, conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        guard !protocols.isEmpty else { return [] }
        return [try ExtensionDeclSyntax("extension \(type.trimmed): SwiftCompilerPlugin.CompilerPlugin {}")]
    }
}

private struct PluginMessage: DiagnosticMessage {
    let message: String
    var diagnosticID: MessageID { MessageID(domain: "SwiftTLA", id: "model-plugin") }
    var severity: DiagnosticSeverity { .error }
    init(_ message: String) { self.message = message }
}

@main
struct SwiftTLAModelPluginMacro: SwiftCompilerPlugin.CompilerPlugin {
    let providingMacros: [any Macro.Type] = [ModelPluginMacro.self, CheckMacro.self, AssumptionCheckMacro.self]
}
