import SwiftSyntax

extension Gate {
    /// Resolve references at the constructor, before either backend builds the owner's wiring.
    package struct LinkedBinding {
        package let label: String
        package let target: String
        package let path: KeyPathExprSyntax

        package init?(_ argument: LabeledExprSyntax) {
            guard let label = argument.label?.text, let path = argument.expression.as(KeyPathExprSyntax.self),
                  path.root?.trimmedDescription == "Self", path.components.count == 1,
                  let target = path.components.first?.component.as(KeyPathPropertyComponentSyntax.self)?.declName.baseName.text,
                  target.hasPrefix("$") else { return nil }
            self.label = label
            self.target = String(target.dropFirst())
            self.path = path
        }
    }

    /// The caller checks each constructor against the declared service types. A copy's
    /// ID varies at runtime, but every construction of the role uses its declared routes.
    package static func linkedConstructors(in owner: StructDeclSyntax, copies role: String) -> [FunctionCallExprSyntax] {
        let visitor = CopyConstructors(role: role)
        visitor.walk(owner.memberBlock)
        return visitor.calls
    }

    private final class CopyConstructors: SyntaxVisitor {
        let door: String
        var calls: [FunctionCallExprSyntax] = []

        init(role: String) {
            door = "$" + role
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            guard let access = node.calledExpression.as(MemberAccessExprSyntax.self), access.declName.baseName.text == "insert",
                  let base = access.base, let constructor = node.arguments.first?.expression.as(FunctionCallExprSyntax.self)
            else { return .visitChildren }
            if base.as(DeclReferenceExprSyntax.self)?.baseName.text == door ||
                (base.as(MemberAccessExprSyntax.self)?.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self)
                 && base.as(MemberAccessExprSyntax.self)?.declName.baseName.text == door) {
                calls.append(constructor)
            }
            return .visitChildren
        }
    }
}
