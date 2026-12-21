import SwiftSyntax
import SwiftTLACheckedModel

extension Gate {
    package struct EnabledSelection {
        package let index: Int
        package let argument: (value: ExprSyntax, type: TypeSyntax)?
    }

    /// Resolve a generated Action case against the explicit input declarations in source order.
    /// The caller checks the argument in its own expression context.
    package static func enabledSelection<Input>(
        _ call: FunctionCallExprSyntax, in inputs: [Input], method: KeyPath<Input, FunctionDeclSyntax>
    ) throws(HeaderError) -> EnabledSelection {
        func single(_ invocation: FunctionCallExprSyntax) -> LabeledExprSyntax? {
            guard invocation.trailingClosure == nil, invocation.additionalTrailingClosures.isEmpty,
                  invocation.arguments.count == 1 else { return nil }
            return invocation.arguments.first
        }
        func spelling(_ name: TokenSyntax) -> String { name.identifier?.name ?? name.text }
        guard let query = single(call), query.label == nil else {
            throw HeaderError(message: "Use isEnabled(.action(.step)).", source: call)
        }
        guard let selection = query.expression.as(FunctionCallExprSyntax.self),
              let selector = selection.calledExpression.as(MemberAccessExprSyntax.self), selector.base == nil,
              selector.declName.baseName.text == "action", let selected = single(selection), selected.label == nil else {
            throw HeaderError(message: "Use .action with a case of this model's Action.", source: query.expression)
        }
        let step = selected.expression
        let invocation = step.as(FunctionCallExprSyntax.self)
        guard let member = (invocation?.calledExpression ?? step).as(MemberAccessExprSyntax.self),
              member.base == nil || member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Action",
              member.declName.argumentNames == nil,
              let index = inputs.firstIndex(where: { spelling($0[keyPath: method].name) == spelling(member.declName.baseName) }) else {
            throw HeaderError(message: "Select a generated Action case of this model.", source: step)
        }
        let parameters = inputs[index][keyPath: method].signature.parameterClause.parameters
        if parameters.isEmpty, invocation == nil { return EnabledSelection(index: index, argument: nil) }
        guard parameters.count <= 1 else {
            throw HeaderError(message: "Select an action with at most one parameter.", source: step)
        }
        guard let parameter = parameters.first, let invocation, let argument = single(invocation),
              argument.label.map(spelling) == spelling(InputParameter.payloadLabel(parameter)) else {
            throw HeaderError(message: "Supply the generated Action case's declared arguments and labels.", source: step)
        }
        return EnabledSelection(index: index, argument: (argument.expression, parameter.type))
    }
}

extension ExprReader {
    func enabled(_ call: FunctionCallExprSyntax, _ scope: inout Scope) throws(Refusal) -> Expr {
        let selection: Gate.EnabledSelection
        do {
            selection = try Gate.enabledSelection(call, in: selectedActions, method: \.self)
        } catch {
            throw refuse(error.source, error.message)
        }
        let id = ActionID(selection.index)
        guard let argument = selection.argument else { return .enabled(id, [], at: span(call)) }
        let type = try TypeReader(expressions: self).read(argument.type)
        let value = try read(argument.value, &scope, expecting: type)
        guard value.type == type else { throw refuse(argument.value, "This action takes a value of type \(type).") }
        return .enabled(id, [value], at: span(call))
    }
}
