import TLAPlusSyntax

extension SyntaxProtocol {
    /// The nearest expressions below this node, in source order.
    var operands: [ExprSyntax] {
        var result: [ExprSyntax] = []
        var pending = Array(children(viewMode: .sourceAccurate).reversed())
        while let node = pending.popLast() {
            if let expression = node.as(ExprSyntax.self) {
                result.append(expression)
            } else {
                pending += node.children(viewMode: .sourceAccurate).reversed()
            }
        }
        return result
    }
}

extension ExprSyntax {
    /// The operator token of a prefix, infix or postfix expression.
    var operatorText: String? {
        if let node = self.as(PrefixOperatorExprSyntax.self) { return node.operator.text }
        if let node = self.as(InfixOperatorExprSyntax.self) { return node.operator.text }
        return self.as(PostfixOperatorExprSyntax.self)?.operator.text
    }
}
