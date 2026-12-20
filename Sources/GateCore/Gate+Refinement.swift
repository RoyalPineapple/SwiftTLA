import SwiftSyntax

extension Gate {
    static func refinementTarget(_ type: TypeSyntax) -> String? {
        if let simple = type.as(IdentifierTypeSyntax.self), simple.genericArgumentClause == nil { return simple.name.text }
        guard let member = type.as(MemberTypeSyntax.self), member.genericArgumentClause == nil,
              let owner = refinementTarget(member.baseType) else { return nil }
        return owner + "." + member.name.text
    }

    /// The attached macro sees one declaration, and the module gate sees the target as well.
    /// Both read a direct call to the declared target, with one label for each supplied value.
    package static func refinementInitializer(result: TypeSyntax, expression: ExprSyntax) -> FunctionCallExprSyntax? {
        guard let target = refinementTarget(result),
              let call = expression.as(FunctionCallExprSyntax.self),
              call.calledExpression.trimmedDescription == target,
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              call.arguments.allSatisfy({ $0.label != nil }) else { return nil }
        return call
    }
}
