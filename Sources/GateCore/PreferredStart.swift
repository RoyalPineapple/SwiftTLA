import SwiftSyntax

extension ExprReader {
    func preferredStart(_ body: CodeBlockItemListSyntax, fields: Set<String>) throws(Refusal) -> [String: ExprSyntax] {
        let item = body.first?.item
        let expression = item?.as(ExprSyntax.self) ?? item?.as(ReturnStmtSyntax.self)?.expression
        guard body.count == 1, let call = expression?.as(FunctionCallExprSyntax.self),
            [".init", "Self"].contains(call.calledExpression.trimmedDescription),
            call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else {
            throw refuse(body, .preferredStartShape)
        }
        var result: [String: ExprSyntax] = [:]
        for argument in call.arguments {
            guard let label = argument.label?.text, fields.contains(label) else {
                throw refuse(argument, .preferredStartUnknownField(argument.label?.text ?? argument.expression.trimmedDescription))
            }
            guard result.updateValue(argument.expression, forKey: label) == nil else {
                throw refuse(argument, .preferredStartRepeatedField(label))
            }
        }
        return result
    }
}
