import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

/// Authored operands recorded as the parser accepts an operation in an independent step.
struct SwiftOperationAssumption: Sendable {
    enum Operand: Sendable {
        case field(String)
        case integer(Int)
    }

    enum Operation: Sendable {
        case guardField(String)
        case addition(target: String, operand: Operand)
        case copy(target: String, source: String)
        case lessThan(target: String, left: String, right: Operand)
        case setInsertion(target: String, element: String)
    }

    let action: String
    let path: [Int]
    let offset: Int
    let length: Int
    let operation: Operation
}

extension ParserSession {
    /// A bare name must still resolve to the field at this occurrence. The same spelling can name a parameter or a local.
    func swiftAssumptionField(_ expression: ExprSyntax, scope: TypedFacadeScope) -> AuthoredStateBinding.Field? {
        guard swiftAssumptionAction != nil, authoredState.namesFieldsBare else { return nil }
        let name: String?
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            name = scope.declaredField(for: reference)
        } else {
            name = authoredField(expression, scope: scope)?.0
        }
        guard let name else { return nil }
        return authoredStateFields.first { $0.field.name.utf8.elementsEqual(name.utf8) }
    }

    func swiftAssumptionInteger(_ expression: ExprSyntax, scope: TypedFacadeScope) -> SwiftOperationAssumption.Operand? {
        if let field = swiftAssumptionField(expression, scope: scope), field.type == .int { return .field(field.field.name) }
        return SourceIntegerLiteral.value(expression).map(SwiftOperationAssumption.Operand.integer)
    }

    func recordSwiftOperation(_ operation: SwiftOperationAssumption.Operation, at source: some SyntaxProtocol) {
        guard let action = swiftAssumptionAction else { return }
        swiftOperationAssumptions.append(.init(action: action, path: structuralPath(of: source),
            offset: source.positionAfterSkippingLeadingTrivia.utf8Offset, length: source.trimmedLength.utf8Length, operation: operation))
    }

    func recordSwiftBinaryAssignment(
        _ operation: StateExpr,
        target: ExprSyntax, value: ExprSyntax, scope: TypedFacadeScope
    ) {
        guard swiftAssumptionAction != nil,
              let field = swiftAssumptionField(target, scope: scope) else { return }
        let left: ExprSyntax, right: ExprSyntax
        if let infix = value.as(InfixOperatorExprSyntax.self) {
            left = infix.leftOperand
            right = infix.rightOperand
        } else if let sequence = value.as(SequenceExprSyntax.self), sequence.elements.count == 3,
                  let first = sequence.elements.first, let last = sequence.elements.last {
            left = first
            right = last
        } else {
            return
        }
        guard let first = swiftAssumptionField(left, scope: scope), first.type == .int,
              let second = swiftAssumptionInteger(right, scope: scope) else { return }
        switch operation {
        case .lessThan where field.type == .bool:
            recordSwiftOperation(.lessThan(target: field.field.name, left: first.field.name, right: second), at: value)
        case .add where field.type == .int && field.field.name.utf8.elementsEqual(first.field.name.utf8):
            // Only a read of the target itself has the same operands as compound addition.
            recordSwiftOperation(.addition(target: field.field.name, operand: second), at: value)
        default:
            break
        }
    }
}
