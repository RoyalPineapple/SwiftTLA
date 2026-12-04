import SwiftSyntax
import SwiftSyntaxBuilder

/// A callee is finalized before its caller. Reading its rewritten body therefore
/// includes values forwarded to children and values used only on a failure path.
func pruningUnusedActionParameters(_ visitor: FunctionDeclSyntax) -> FunctionDeclSyntax {
    guard var body = visitor.body else { return visitor }
    var items = Array(body.statements)
    let calls = ActionPartArguments()
    for index in items.indices.reversed() {
        guard var function = items[index].item.as(FunctionDeclSyntax.self),
              function.name.text.hasPrefix("_actionPart"), let original = function.body else { continue }
        let parameters = Array(function.signature.parameterClause.parameters)
        guard parameters.count >= 2 else { continue }
        var rewritten = calls.removed.isEmpty ? original : calls.rewrite(original).cast(CodeBlockSyntax.self)
        let names = rewritten.tokens(viewMode: .sourceAccurate).reduce(into: [String: Int]()) { counts, token in
            if case .identifier = token.tokenKind { counts[token.text, default: 0] += 1 }
        }
        let unused = parameters.dropLast(2).indices.filter { position in
            parameters[position].secondName.map { names[$0.text] == nil } ?? false
        }
        if !unused.isEmpty {
            calls.removed[function.name.text] = Dictionary(uniqueKeysWithValues: unused.map {
                ($0, parameters[$0].secondName!.text)
            })
            let needed = parameters.enumerated().compactMap { unused.contains($0.offset) ? nil : $0.element }
            function.signature.parameterClause.parameters = FunctionParameterListSyntax(needed)
        }
        // A superseded assignment still evaluates and can throw.
        if var first = rewritten.statements.first, var attempt = first.item.as(DoStmtSyntax.self),
           let statement = attempt.body.statements.first, let declaration = statement.item.as(VariableDeclSyntax.self),
           declaration.bindings.count == 1, let binding = declaration.bindings.first,
           let local = binding.pattern.as(IdentifierPatternSyntax.self), names[local.identifier.text] == 1 {
            let discard: CodeBlockItemSyntax = "\n_ = \(raw: local.identifier.text)\n"
            attempt.body.statements = CodeBlockItemListSyntax([statement, discard] + Array(attempt.body.statements.dropFirst()))
            first.item = .stmt(StmtSyntax(attempt))
            rewritten.statements = CodeBlockItemListSyntax([first] + Array(rewritten.statements.dropFirst()))
        }
        function.body = rewritten
        items[index].item = .decl(DeclSyntax(function))
    }
    guard calls.valid else { return visitor }
    body.statements = CodeBlockItemListSyntax(items)
    return visitor.with(\.body, body)
}

private final class ActionPartArguments: SyntaxRewriter {
    var removed: [String: [Int: String]] = [:]
    private(set) var valid = true

    override func visit(_ node: FunctionCallExprSyntax) -> ExprSyntax {
        let visited = super.visit(node)
        guard let name = node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text,
              let omitted = removed[name], var call = visited.as(FunctionCallExprSyntax.self) else { return visited }
        let arguments = Array(call.arguments)
        // Removing the evaluation of anything except the original local read could change a transition.
        guard omitted.allSatisfy({ index, name in
            arguments.indices.contains(index) && arguments[index].label == nil &&
                arguments[index].expression.as(DeclReferenceExprSyntax.self)?.baseName.text == name
        }) else { valid = false; return visited }
        call.arguments = LabeledExprListSyntax(arguments.enumerated().compactMap {
            omitted[$0.offset] == nil ? $0.element : nil
        })
        return ExprSyntax(call)
    }
}
