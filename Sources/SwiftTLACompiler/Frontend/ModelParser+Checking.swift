import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftTLA

extension ParserSession {
    func decodeCheckingExpression(_ expression: ExprSyntax, scope: TypedFacadeScope) -> StateExpr? {
        if authoredState.namesFieldsBare, let member = expression.as(MemberAccessExprSyntax.self),
           compilerGrammarName(in: member.base) == "Checking", member.declName.baseName.text == "level" {
            return .checkingLevel
        }
        if let member = expression.as(MemberAccessExprSyntax.self),
           ["checkingLevel", "checkingDiameter"].contains(member.declName.baseName.sourceIdentifierName),
           let owner = member.base?.as(DeclReferenceExprSyntax.self), scope.isCheckingScope(owner) {
            return member.declName.baseName.sourceIdentifierName == "checkingLevel"
                ? .checkingLevel : .checkingDiameter
        }
        if let member = expression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "maximumLevel",
           let owner = member.base?.as(DeclReferenceExprSyntax.self), scope.isCheckingSummary(owner) {
            return .checkingDiameter
        }
        return nil
    }
}
