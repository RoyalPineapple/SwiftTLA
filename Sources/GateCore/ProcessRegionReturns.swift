import SwiftSyntax

/// The return of a procedure or closure owns its own scope. Only returns
/// from the process region choose whether that process proceeds or ends.
final class ProcessRegionReturns: SyntaxVisitor {
    private(set) var found = false
    private(set) var value: ExprSyntax?

    init(in items: [CodeBlockItemSyntax]) {
        super.init(viewMode: .sourceAccurate)
        for item in items { walk(item) }
    }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    override func visit(_ node: ReturnStmtSyntax) -> SyntaxVisitorContinueKind {
        found = true
        if value == nil { value = node.expression }
        return .skipChildren
    }

    func booleanRegion(
        _ items: [CodeBlockItemSyntax], at source: CodeBlockItemSyntax, expressions: ExprReader
    ) throws(Refusal) -> [CodeBlockItemSyntax] {
        let rewriter = BooleanReturnRewriter(viewMode: .sourceAccurate)
        var result: [CodeBlockItemSyntax] = []
        for item in items {
            guard let rewritten = rewriter.rewrite(item).as(CodeBlockItemSyntax.self) else {
                throw expressions.refuse(source, "This process region has no synchronous return body.")
            }
            result.append(rewritten)
        }
        let returned = ReturnStmtSyntax(returnKeyword: .keyword(.return, leadingTrivia: .newline, trailingTrivia: .space),
            expression: ExprSyntax(BooleanLiteralExprSyntax(literal: .keyword(.true))))
        result.append(CodeBlockItemSyntax(item: .stmt(StmtSyntax(returned))))
        return result
    }
}

private final class BooleanReturnRewriter: SyntaxRewriter {
    override func visit(_ node: ClosureExprSyntax) -> ExprSyntax { ExprSyntax(node) }
    override func visit(_ node: FunctionDeclSyntax) -> DeclSyntax { DeclSyntax(node) }
    override func visit(_ node: ReturnStmtSyntax) -> StmtSyntax {
        StmtSyntax(node.with(\.expression, ExprSyntax(BooleanLiteralExprSyntax(literal: .keyword(.false, leadingTrivia: .space)))))
    }
}
