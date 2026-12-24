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
    /// Linked copies are made by `$role.insert(Model(...), forKey: id)`, owned ones by `role[id] = Model(...)`.
    package static func linkedConstructors(in owner: StructDeclSyntax, copies role: String) -> [FunctionCallExprSyntax] {
        let visitor = CopyConstructors(role: role)
        visitor.walk(owner.memberBlock)
        return visitor.calls
    }

    private final class CopyConstructors: SyntaxVisitor {
        let role: String
        var calls: [FunctionCallExprSyntax] = []

        init(role: String) {
            self.role = role
            super.init(viewMode: .sourceAccurate)
        }

        /// `name` or `self.name`.
        private func names(_ base: ExprSyntax, _ name: String) -> Bool {
            if base.as(DeclReferenceExprSyntax.self)?.baseName.text == name { return true }
            guard let member = base.as(MemberAccessExprSyntax.self) else { return false }
            return member.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self)
                && member.declName.baseName.text == name
        }

        override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            guard let access = node.calledExpression.as(MemberAccessExprSyntax.self), access.declName.baseName.text == "insert",
                  let base = access.base, let constructor = node.arguments.first?.expression.as(FunctionCallExprSyntax.self)
            else { return .visitChildren }
            if names(base, "$" + role) { calls.append(constructor) }
            return .visitChildren
        }

        /// `role[id] = Model(...)`, as the parser leaves it before operators are folded.
        override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
            let elements = Array(node.elements)
            guard elements.count == 3, elements[1].is(AssignmentExprSyntax.self),
                  let target = elements[0].as(SubscriptCallExprSyntax.self), names(target.calledExpression, role),
                  let constructor = elements[2].as(FunctionCallExprSyntax.self) else { return .visitChildren }
            calls.append(constructor)
            return .visitChildren
        }

        /// The same assignment once operators are folded.
        override func visit(_ node: InfixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
            guard node.operator.is(AssignmentExprSyntax.self),
                  let target = node.leftOperand.as(SubscriptCallExprSyntax.self), names(target.calledExpression, role),
                  let constructor = node.rightOperand.as(FunctionCallExprSyntax.self) else { return .visitChildren }
            calls.append(constructor)
            return .visitChildren
        }
    }
}
