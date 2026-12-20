import SwiftSyntax

extension Gate {
    /// The attached macro sees one declaration, and the module gate sees the target as well.
    /// Both read a direct call to the declared target, with one label for each supplied value.
    package static func refinementInitializer(result: TypeSyntax, expression: ExprSyntax) -> FunctionCallExprSyntax? {
        guard let target = result.as(IdentifierTypeSyntax.self), target.genericArgumentClause == nil,
              let call = expression.as(FunctionCallExprSyntax.self),
              call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == target.name.text,
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              call.arguments.allSatisfy({ $0.label != nil }) else { return nil }
        return call
    }
}
