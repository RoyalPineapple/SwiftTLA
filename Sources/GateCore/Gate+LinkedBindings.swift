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
        let role: String
        let door: String
        var calls: [FunctionCallExprSyntax] = []

        init(role: String) {
            self.role = role
            door = "$" + role
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

        /// An owned copy is inserted by assignment: `ms[id] = Model(...)`.
        override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
            let parts = Array(node.elements)
            guard parts.count == 3, parts[1].is(AssignmentExprSyntax.self),
                  let subscripted = parts[0].as(SubscriptCallExprSyntax.self)?.calledExpression,
                  let constructor = parts[2].as(FunctionCallExprSyntax.self) else { return .visitChildren }
            if names(subscripted, role) { calls.append(constructor) }
            return .visitChildren
        }

        override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
            guard node.operator.is(AssignmentExprSyntax.self),
                  let subscripted = node.leftOperand.as(SubscriptCallExprSyntax.self)?.calledExpression,
                  let constructor = node.rightOperand.as(FunctionCallExprSyntax.self) else { return .visitChildren }
            if names(subscripted, role) { calls.append(constructor) }
            return .visitChildren
        }

        /// `name` or `self.name`.
        private func names(_ base: ExprSyntax, _ name: String) -> Bool {
            if let reference = base.as(DeclReferenceExprSyntax.self) { return reference.baseName.text == name }
            guard let access = base.as(MemberAccessExprSyntax.self),
                  access.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) else { return false }
            return access.declName.baseName.text == name
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            guard let access = node.calledExpression.as(MemberAccessExprSyntax.self), access.declName.baseName.text == "insert",
                  let base = access.base, let constructor = node.arguments.first?.expression.as(FunctionCallExprSyntax.self)
            else { return .visitChildren }
            if names(base, door) { calls.append(constructor) }
            return .visitChildren
        }
    }
}
