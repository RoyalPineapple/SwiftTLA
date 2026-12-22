import SwiftSyntax

extension ExprReader {
    func preferredStart(_ body: CodeBlockItemListSyntax, fields: Set<String>) throws(Refusal) -> [String: ExprSyntax] {
        let item = body.first?.item
        let expression = item?.as(ExprSyntax.self) ?? item?.as(ReturnStmtSyntax.self)?.expression
        guard body.count == 1, let call = expression?.as(FunctionCallExprSyntax.self),
            [".init", "State"].contains(call.calledExpression.trimmedDescription),
            call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else {
            throw refuse(body, "Give the preferred start with a single State initializer.")
        }
        var result: [String: ExprSyntax] = [:]
        for argument in call.arguments {
            guard let label = argument.label?.text, fields.contains(label),
                result.updateValue(argument.expression, forKey: label) == nil else {
                throw refuse(argument, "Name each initial State field once.")
            }
        }
        return result
    }
}
