import SwiftSyntax
import SwiftTLA

/// The occurrences accepted by the source parser, before atomic scheduling changes their operands or writes.
struct FieldIdentitySourceAction: Sendable {
    enum CollectionMutation: String, Sendable {
        case insert
        case remove
        case append
    }

    enum Operation: Sendable {
        case guardValue(StateExpr)
        case assignment(target: String, value: StateExpr, mutation: CollectionMutation?)
    }

    struct Row: Sendable {
        let operation: Operation
        let offset: Int
        let length: Int
        let path: [Int]
    }

    let action: String
    let ordinal: Int
    let offset: Int
    let rows: [Row]

    init?(_ action: StructModelSyntax.ActionMethod, ordinal: Int, statements: [AlgorithmStatementModel]) {
        guard action.parameters.isEmpty, statements.count == action.body.count else { return nil }
        var rows: [Row] = []
        for (statement, item) in zip(statements, action.body) {
            let syntax = item.item.as(ExprSyntax.self) ?? item.item.as(ExpressionStmtSyntax.self)?.expression
            guard let syntax else { return nil }
            let operation: Operation
            switch statement {
            case .when(let value, nil, false):
                guard let call = syntax.as(FunctionCallExprSyntax.self),
                      ModelPrimitive.require.call(in: call.calledExpression) != nil else { return nil }
                operation = .guardValue(value)
            case .set(.root(let target), let value):
                if let call = syntax.as(FunctionCallExprSyntax.self) {
                    guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                          member.base != nil, member.declName.argumentNames == nil,
                          call.arguments.count == 1, call.arguments.first?.label == nil,
                          call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
                          let mutation = CollectionMutation(rawValue: member.declName.baseName.sourceIdentifierName) else {
                        return nil
                    }
                    operation = .assignment(target: target, value: value, mutation: mutation)
                } else {
                    operation = .assignment(target: target, value: value, mutation: nil)
                }
            default:
                return nil
            }
            rows.append(.init(operation: operation, offset: syntax.positionAfterSkippingLeadingTrivia.utf8Offset,
                length: syntax.trimmedLength.utf8Length, path: structuralPath(of: syntax)))
        }
        self.action = action.formalName
        self.ordinal = ordinal
        offset = action.function.positionAfterSkippingLeadingTrivia.utf8Offset
        self.rows = rows
    }
}
