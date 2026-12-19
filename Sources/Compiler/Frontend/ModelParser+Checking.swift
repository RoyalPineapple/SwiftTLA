import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftTLA

extension ParserSession {
    func decodeCheckingExpression(_ expression: ExprSyntax, scope: TypedFacadeScope) -> StateExpr? {
        if let member = expression.as(MemberAccessExprSyntax.self),
           ["checkingLevel", "checkingDiameter"].contains(member.declName.baseName.sourceIdentifierName),
           let owner = member.base?.as(DeclReferenceExprSyntax.self), scope.isCheckingScope(owner) {
            return member.declName.baseName.sourceIdentifierName == "checkingLevel"
                ? .checkingLevel : .checkingDiameter
        }
        return nil
    }
}
