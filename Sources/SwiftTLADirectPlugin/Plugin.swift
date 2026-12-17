import SwiftCompilerPlugin
import SwiftSyntax
import SwiftSyntaxMacros

@main
struct SwiftTLADirectPlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [DirectlyCheckedMacro.self, MarkerMacro.self]
}

/// A marker that `DirectlyCheckedMacro` reads. It writes nothing itself.
struct MarkerMacro: PeerMacro {
    static func expansion(
        of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol, in context: some MacroExpansionContext
    ) -> [DeclSyntax] { [] }
}

struct DirectlyCheckedMacro: MemberMacro, MemberAttributeMacro, ExtensionMacro {
    static func expansion(
        of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax], in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        try DirectGlue(declaration).process == nil ? [] : ["var control = ProcessControl()"]
    }

    /// A call of a procedure must take the method that notes the call, not the authored function.
    static func expansion(
        of node: AttributeSyntax, attachedTo declaration: some DeclGroupSyntax,
        providingAttributesFor member: some DeclSyntaxProtocol, in context: some MacroExpansionContext
    ) -> [AttributeSyntax] {
        guard let function = member.as(FunctionDeclSyntax.self), DirectGlue.has("Procedure", function.attributes) else { return [] }
        return ["@_disfavoredOverload"]
    }

    static func expansion(
        of node: AttributeSyntax, attachedTo declaration: some DeclGroupSyntax, providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax], in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        let glue = try DirectGlue(declaration, named: type.trimmedDescription)
        let source = "extension \(type.trimmed): \(glue.process == nil ? "DirectModel" : "DirectModel, DirectProcessModel") {\n\(glue.members)\n}"
        guard let written = DeclSyntax(stringLiteral: source).as(ExtensionDeclSyntax.self) else {
            throw GlueError("The written conformance is not an extension:\n\(source)")
        }
        return [written]
    }
}

struct GlueError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
