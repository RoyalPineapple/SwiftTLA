import SwiftSyntax
import SwiftTLACheckedModel

extension ExprReader {
    /// A generated Action case names the Swift declaration, regardless of its TLA+ name.
    func enabled(_ call: FunctionCallExprSyntax, _ scope: inout Scope) throws(Refusal) -> Expr {
        func onlyArgument(_ invocation: FunctionCallExprSyntax) -> ExprSyntax? {
            guard invocation.trailingClosure == nil, invocation.additionalTrailingClosures.isEmpty, invocation.arguments.count == 1,
                let first = invocation.arguments.first, first.label == nil else { return nil }
            return first.expression
        }
        guard let selection = onlyArgument(call)?.as(FunctionCallExprSyntax.self),
            let selector = selection.calledExpression.as(MemberAccessExprSyntax.self), selector.base == nil,
            selector.declName.baseName.text == "action", let step = onlyArgument(selection) else {
            throw refuse(call, "Write `isEnabled(.action(.step))` with an action of this model.")
        }
        let invocation = step.as(FunctionCallExprSyntax.self)
        guard let member = (invocation?.calledExpression ?? step).as(MemberAccessExprSyntax.self),
            member.base == nil || member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Action",
            member.declName.argumentNames == nil,
            let index = selectedActions.firstIndex(where: { $0.name.text == member.declName.baseName.text }) else {
            throw refuse(step, "Select a generated Action case of this model.")
        }
        let parameters = selectedActions[index].signature.parameterClause.parameters
        if parameters.isEmpty, invocation == nil { return .enabled(ActionID(index), [], at: span(call)) }
        guard parameters.count == 1, let parameter = parameters.first, let invocation, invocation.arguments.count == 1,
            invocation.trailingClosure == nil, invocation.additionalTrailingClosures.isEmpty, let argument = invocation.arguments.first,
            argument.label?.text == (parameter.firstName.text == "_" ? nil : parameter.firstName.text) else {
            throw refuse(step, "Select a single argument with the label of the generated Action case.")
        }
        let type = try TypeReader(expressions: self).read(parameter.type)
        let value = try read(argument.expression, &scope, expecting: type)
        guard value.type == type else { throw refuse(argument, "This action takes a value of type \(type).") }
        return .enabled(ActionID(index), [value], at: span(call))
    }
}
