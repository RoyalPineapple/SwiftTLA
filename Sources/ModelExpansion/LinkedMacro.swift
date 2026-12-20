import SwiftTLA
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SwiftTLACompiler

/// `@Linked var chime = Chime()`: a member the model does not own. The property's getter is locked, so the model's own
/// code cannot read the member or call it; it reaches the member through its front door, `$chime`, which sends it
/// actions, and its claims read the member with `look($chime.heard)`. The member is stored in `_chime`.
public protocol LinkedExpansion: AccessorMacro, PeerMacro {}

extension LinkedExpansion {
    public static func expansion(of node: AttributeSyntax, providingAccessorsOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [AccessorDeclSyntax] {
        guard let (name, _) = try linkedProperty(declaration) else { return [] }
        let message = "'\(name)' is @Linked: the model does not own it. "
            + "Send it an action with $\(name).send(_:); a claim reads it with look($\(name).field)"
        return [
            "@storageRestrictions(initializes: _\(raw: name)) init(initialValue) { _\(raw: name) = initialValue }",
            """
            @available(*, unavailable, message: \(literal: message))
            get { _\(raw: name) }
            """
        ]
    }

    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        guard let (name, type) = try linkedProperty(declaration) else { return [] }
        return [
            "private var _\(raw: name): \(raw: type)",
            """
            /// The mark of the model's own part, which sends through the door: set by a step of the model's own.
            private var _swiftTLASender_\(raw: name): SwiftTLA.TLAValue.IntegerLiteralType = 1
            """,
            """
            /// The front door of the `@Linked` member `\(raw: name)`: send it actions; a claim reads it with `look`.
            var $\(raw: name): SwiftTLA.LinkedDoor<\(raw: type)> {
                SwiftTLA.LinkedDoor(_\(raw: name), role: \(literal: name), sender: _swiftTLASender_\(raw: name))
            }
            """
        ]
    }

    /// The property's name and the member's type: its annotation, or the type its initial value builds, `Chime(...)`.
    private static func linkedProperty(_ declaration: some DeclSyntaxProtocol) throws -> (String, String)? {
        guard let variable = declaration.as(VariableDeclSyntax.self), variable.bindings.count == 1,
              let binding = variable.bindings.first, binding.accessorBlock == nil,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
              variable.bindingSpecifier.tokenKind == .keyword(.var) else {
            throw SourceParseDiagnostic(message: "Put @Linked on a stored `var` of a @TLAModel struct that holds another "
                + "model: `@Linked var chime = Chime()`.", source: declaration)
        }
        if let modifier = variable.modifiers.first(where: { $0.detail != nil }) {
            throw SourceParseDiagnostic(message: "Remove '\(modifier.trimmedDescription)': nothing can set a @Linked "
                + "member, and its own model's code cannot read it.", source: modifier)
        }
        if let type = binding.typeAnnotation?.type.trimmedDescription { return (name, type) }
        if let call = binding.initializer?.value.as(FunctionCallExprSyntax.self) {
            return (name, call.calledExpression.trimmedDescription)
        }
        throw SourceParseDiagnostic(message: "Give '\(name)' its model's type: `@Linked var \(name): Chime`.", source: binding)
    }
}
