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

    struct Parameter: Sendable {
        let name: String
        let label: String
        let bounds: ClosedRange<Int>
        let offset: Int
        let path: [Int]

        init?(_ parameter: StructModelSyntax.Parameter) {
            let type = parameter.type.tokens(viewMode: .sourceAccurate).map(\.text)
            guard type == ["Int"] || type == ["Swift", ".", "Int"], let syntax = parameter.domain,
                  let bounds = Self.range(syntax) else { return nil }
            name = parameter.name
            label = parameter.label
            self.bounds = bounds
            offset = parameter.syntax.positionAfterSkippingLeadingTrivia.utf8Offset
            path = structuralPath(of: parameter.syntax)
        }

        private static func range(_ syntax: ExprSyntax) -> ClosedRange<Int>? {
            let left: ExprSyntax
            let right: ExprSyntax
            if let infix = syntax.as(InfixOperatorExprSyntax.self),
               infix.operator.as(BinaryOperatorExprSyntax.self)?.operator.text == "..." {
                left = infix.leftOperand
                right = infix.rightOperand
            } else if let sequence = syntax.as(SequenceExprSyntax.self), sequence.elements.count == 3 {
                let elements = Array(sequence.elements)
                guard elements[1].as(BinaryOperatorExprSyntax.self)?.operator.text == "..." else { return nil }
                left = elements[0]
                right = elements[2]
            } else {
                return nil
            }
            guard let lowerSyntax = left.as(IntegerLiteralExprSyntax.self),
                  let upperSyntax = right.as(IntegerLiteralExprSyntax.self),
                  let lower = Int(lowerSyntax.literal.text), let upper = Int(upperSyntax.literal.text),
                  lower >= 0, lower <= upper else { return nil }
            return lower...upper
        }
    }

    struct Row: Sendable {
        let operation: Operation
        let offset: Int
        let length: Int
        let path: [Int]
    }

    let action: String
    let swiftAction: String
    let parameter: Parameter?
    let ordinal: Int
    let offset: Int
    let rows: [Row]

    init?(_ action: StructModelSyntax.ActionMethod, ordinal: Int, statements: [AlgorithmStatementModel]) {
        guard !action.isProcessTurn, action.parameters.count <= 1, statements.count == action.body.count else { return nil }
        if let sourceParameter = action.parameters.first {
            guard let parameter = Parameter(sourceParameter) else { return nil }
            self.parameter = parameter
        } else {
            parameter = nil
        }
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
                          call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else {
                        return nil
                    }
                    // The statement parser lowers field.set(rhs) to the same whole-field write as field = rhs.
                    let name = member.declName.baseName.sourceIdentifierName
                    let mutation = CollectionMutation(rawValue: name)
                    guard name == "set" || mutation != nil else { return nil }
                    operation = .assignment(target: target, value: value, mutation: mutation)
                } else {
                    operation = .assignment(target: target, value: value, mutation: nil)
                }
            default:
                return nil
            }
            rows.append(.init(operation: operation, offset: syntax.positionAfterSkippingLeadingTrivia.utf8Offset,
                length: syntax.trimmedLength.utf8Length, path: structuralPath(of: syntax)))
            // A literal false guard ends the reached source prefix, even if the body contains more statements.
            if case .guardValue(.value(.bool(false))) = operation { break }
        }
        self.action = action.formalName
        swiftAction = action.swiftName
        self.ordinal = ordinal
        offset = action.function.positionAfterSkippingLeadingTrivia.utf8Offset
        self.rows = rows
    }
}
