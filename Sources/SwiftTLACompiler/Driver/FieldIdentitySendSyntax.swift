import SwiftSyntax

extension FieldIdentityProjection {
    /// Verify the caller's action at the public entry, before either dispatch path can inspect its payload.
    static func validatePublicSend(in functions: [FunctionDeclSyntax], machine: StructDeclSyntax) throws {
        let candidates = functions.filter { declaration in
            let parameters = declaration.signature.parameterClause.parameters
            return declaration.name.text == "send" && declaration.genericParameterClause == nil
                && declaration.signature.effectSpecifiers?.asyncSpecifier == nil && declaration.signature.returnClause == nil
                && parameters.count == 1 && parameters.first?.firstName.text == "_"
                && parameters.first?.type.as(IdentifierTypeSyntax.self)?.name.text == "Action"
        }
        let diagnostic = "public send must forward the original action to typed dispatch and fallback"
        guard candidates.count == 1, let send = candidates.first else { throw invalid(diagnostic, at: machine) }
        guard send.modifiers.map(\.name.text) == ["public", "mutating"], send.attributes.isEmpty,
              send.genericWhereClause == nil,
              send.signature.effectSpecifiers?.tokens(viewMode: .sourceAccurate).map(\.text) == ["throws"],
              let parameter = send.signature.parameterClause.parameters.first, parameter.secondName?.text == "action",
              parameter.type.tokens(viewMode: .sourceAccurate).map(\.text) == ["Action"],
              parameter.defaultValue == nil, parameter.ellipsis == nil, let statements = send.body?.statements else {
            throw invalid(diagnostic, at: send)
        }
        // A machine whose actions all run the author's methods has no typed dispatch: send is the fallback alone.
        if statements.count == 1, let only = statements.first.flatMap(expression), forwardsAction(only, to: "_applySelected") { return }
        guard statements.count == 2,
              let dispatch = statements.first.flatMap(expression)?.as(IfExprSyntax.self), dispatch.elseBody == nil,
              dispatch.conditions.count == 1, case .expression(let condition)? = dispatch.conditions.first?.condition,
              forwardsAction(condition, to: "_commitSelected"),
              dispatch.body.statements.count == 1, let completed = dispatch.body.statements.first?.item.as(ReturnStmtSyntax.self),
              completed.expression == nil, let fallback = statements.last.flatMap(expression),
              forwardsAction(fallback, to: "_applySelected") else {
            throw invalid(diagnostic, at: send)
        }
    }

    private static func forwardsAction(_ expression: ExprSyntax, to destination: String) -> Bool {
        guard let attempt = expression.as(TryExprSyntax.self), attempt.questionOrExclamationMark == nil,
              let call = attempt.expression.as(FunctionCallExprSyntax.self), directName(call.calledExpression, destination),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty, call.arguments.count == 1,
              let argument = call.arguments.first, argument.label == nil else { return false }
        return directName(argument.expression, "action")
    }
}
