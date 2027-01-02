import SwiftTLACompilerSupport
import SwiftParser
import SwiftSyntax

package enum ModelSpecificationSyntax {

    package static func parameterNames(in closure: ClosureExprSyntax) -> [String] {
        func spelling(_ token: TokenSyntax) -> String { token.identifier?.name ?? token.text }
        switch closure.signature?.parameterClause {
        case .simpleInput(let list): return list.map { spelling($0.name) }
        case .parameterClause(let clause): return clause.parameters.map { spelling($0.secondName ?? $0.firstName) }
        case nil: return []
        }
    }

    static func singleGetterExpression(_ binding: PatternBindingSyntax) -> ExprSyntax? {
        guard let accessors = binding.accessorBlock?.accessors else { return nil }
        let statements: CodeBlockItemListSyntax
        if let body = accessors.as(CodeBlockItemListSyntax.self) {
            statements = body
        } else if let getters = accessors.as(AccessorDeclListSyntax.self),
                  getters.count == 1,
                  let getter = getters.first,
                  getter.accessorSpecifier.tokenKind == .keyword(.get),
                  getter.effectSpecifiers == nil,
                  let body = getter.body {
            statements = body.statements
        } else {
            return nil
        }
        guard statements.count == 1, let statement = statements.first else {
            return nil
        }
        let expression: ExprSyntax?
        if case .expr(let value) = statement.item {
            expression = value
        } else {
            expression = statement.item.as(ReturnStmtSyntax.self)?.expression
        }
        return expression
    }

    /// The one expression of a body: `a` or `return a`.
    static func singleExpression(in statements: CodeBlockItemListSyntax) -> ExprSyntax? {
        guard statements.count == 1, let statement = statements.first else { return nil }
        switch statement.item {
        case .expr(let expression): return expression
        case .stmt(let statement):
            if let returned = statement.as(ReturnStmtSyntax.self) { return returned.expression }
            return statement.as(ExpressionStmtSyntax.self)?.expression
        default: return nil
        }
    }
}
