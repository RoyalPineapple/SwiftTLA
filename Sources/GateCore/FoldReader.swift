import SwiftSyntax
import SwiftTLACheckedModel

extension ExprReader {
    func mapSum(_ call: FunctionCallExprSyntax, _ scope: inout Scope) throws(Refusal) -> Expr? {
        let name = call.calledExpression.trimmedDescription
        guard name == "SwiftTLA.sum" || name == "sum" && scope.functions("sum").isEmpty else { return nil }
        guard call.arguments.count == 2, let first = call.arguments.first, first.label == nil,
            let second = call.arguments.last, second.label?.text == "over", call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty
        else { throw refuse(call, "Write `sum(map, over: keys)` with a set of keys.") }
        let map = try read(first.expression, &scope)
        let keys = try read(second.expression, &scope, expecting: map.type.mapTypes.map { .set($0.key) })
        return try apply(.mapSum, [map, keys], call, span(call))
    }

    /// The two arithmetic folds combine one Int with the result for the suffix.
    /// Require exactly the two bound operands so no other expression is discarded.
    func foldRight(_ call: FunctionCallExprSyntax, array: Expr, _ scope: inout Scope) throws(Refusal) -> Expr {
        let form = "Write `values.foldRight(initial) { value, total in value + total }` or use `*` with Int values."
        guard let initial = call.arguments.first, initial.label == nil, call.additionalTrailingClosures.isEmpty,
            call.arguments.count == (call.trailingClosure == nil ? 2 : 1), call.arguments.last?.label == nil,
            let closure = call.trailingClosure ?? call.arguments.last?.expression.as(ClosureExprSyntax.self),
            closure.statements.count == 1, let statement = closure.statements.first,
            let expression = statement.item.as(ExprSyntax.self) ?? statement.item.as(ReturnStmtSyntax.self)?.expression,
            let binary = expression.as(InfixOperatorExprSyntax.self),
            let operation = binary.operator.as(BinaryOperatorExprSyntax.self)?.operator.text, operation == "+" || operation == "*"
        else { throw refuse(call, form) }
        var names = ["$0", "$1"]
        if let signature = closure.signature {
            guard signature.capture == nil, case .simpleInput(let parameters) = signature.parameterClause,
                parameters.count == 2 else { throw refuse(signature, form) }
            names = parameters.map { $0.name.text }
        }
        guard names[0] != names[1], !names.contains("_"),
            binary.leftOperand.as(DeclReferenceExprSyntax.self)?.baseName.text == names[0],
            binary.rightOperand.as(DeclReferenceExprSyntax.self)?.baseName.text == names[1]
        else { throw refuse(closure, form) }
        let seed = try read(initial.expression, &scope, expecting: .int)
        return try apply(operation == "+" ? .foldSum : .foldProduct, [array, seed], call, span(call))
    }
}
