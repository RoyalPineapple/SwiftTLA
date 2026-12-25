import SwiftSyntax

extension Gate {
    /// The members whose turns the holder runs itself, `try model.run(turn)`: they have no turns of their own in the
    /// holder, so its inputs never wait for them. Every other member's turns the library runs, and the holder takes
    /// an input only once they are idle. The gate, the macro and the export all read it here.
    package static func drivenMembers(of declaration: StructDeclSyntax) -> Set<String> {
        final class Finder: SyntaxVisitor {
            var names: Set<String> = []
            override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
                // `run(turn)`: one unlabeled turn. A member's own `@Action` named `run` is a call of it, which the
                // reader tells apart where it knows the member's actions.
                if let access = node.calledExpression.as(MemberAccessExprSyntax.self), access.declName.baseName.text == "run",
                   node.arguments.count == 1, node.arguments.first?.label == nil, let base = access.base {
                    if let name = base.as(DeclReferenceExprSyntax.self)?.baseName.text {
                        names.insert(name)
                    } else if let inner = base.as(MemberAccessExprSyntax.self), inner.base?.trimmedDescription == "self" {
                        names.insert(inner.declName.baseName.text)
                    }
                }
                return .visitChildren
            }
        }
        let finder = Finder(viewMode: .sourceAccurate)
        for member in declaration.memberBlock.members {
            if let function = member.decl.as(FunctionDeclSyntax.self) { finder.walk(function) }
        }
        return finder.names
    }
}
