import SwiftTLACompilerSupport
import SwiftSyntax
import SwiftTLA

extension ParserSession {

    /// The enum type of a value passed unconverted to the abstract model. Only an enum needs it: its literal's formal
    /// encoding (a string or a model value) does not say which Swift enum it belongs to.
    func enumValueType(_ expression: ExprSyntax) -> CompiledValueType? {
        guard case .named(let name)? = typedFacadeValueType(expression, scope: sourceScope), !name.hasSuffix("?")
        else { return nil }
        return .named(name)
    }

    func generatedFieldName(_ expression: ExprSyntax) -> String? {
        guard let keyPath = expression.as(KeyPathExprSyntax.self),
              keyPath.root == nil, keyPath.components.count == 1,
              let field = keyPath.components.first?.component.as(KeyPathPropertyComponentSyntax.self),
              field.genericArgumentClause == nil else { return nil }
        return field.declName.baseName.sourceIdentifierName
    }

}
