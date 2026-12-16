import SwiftSyntax
import SwiftTLA

/// The authored call order for the initial single-process, straight-line native route.
struct ProcessTransitionSource: Sendable {
    struct Call: Sendable {
        let formalName: String
        let swiftName: String
        let ordinal: Int
        let offset: Int
        let path: [Int]
    }

    let owner: String
    let calls: [Call]

    init?(model: StructModelSyntax) {
        guard let process = model.process, process.parameter == nil, model.procedures.isEmpty, model.effectDeclaration == nil,
              let body = process.function.body,
              let invocations = ProcessFlow.directUnitInvocations(in: body.statements),
              invocations.count == model.actions.count, model.actions.allSatisfy(\.isProcessTurn) else { return nil }

        var calls: [Call] = []
        var methods: Set<String> = []
        for (ordinal, invocation) in invocations.enumerated() {
            guard methods.insert(invocation.name).inserted,
                  let turn = model.actions.first(where: { $0.swiftName.utf8.elementsEqual(invocation.name.utf8) }),
                  turn.function.signature.parameterClause.parameters.isEmpty, turn.function.signature.effectSpecifiers == nil,
                  turn.function.signature.returnClause == nil, Self.isStraightLineTurn(turn.body) else { return nil }
            calls.append(.init(formalName: turn.formalName, swiftName: turn.swiftName, ordinal: ordinal,
                offset: invocation.syntax.positionAfterSkippingLeadingTrivia.utf8Offset, path: structuralPath(of: invocation.syntax)))
        }
        owner = process.name
        self.calls = calls
    }

    private static func isStraightLineTurn(_ body: CodeBlockItemListSyntax) -> Bool {
        var wrote = false
        for statement in body {
            guard let expression = statement.item.as(ExprSyntax.self) ?? statement.item.as(ExpressionStmtSyntax.self)?.expression
            else { return false }
            if let call = expression.as(FunctionCallExprSyntax.self) {
                guard !wrote, ModelPrimitive.require.call(in: call.calledExpression) != nil,
                      let argument = call.arguments.first,
                      argument.expression.as(BooleanLiteralExprSyntax.self)?.literal.text != "false" else { return false }
            } else {
                guard isAssignment(expression) else { return false }
                wrote = true
            }
        }
        return true
    }

    private static func isAssignment(_ expression: ExprSyntax) -> Bool {
        if StructModelSyntax.splitAssignment(expression) != nil { return true }
        let operation: String?
        if let sequence = expression.as(SequenceExprSyntax.self), sequence.elements.count >= 3 {
            operation = Array(sequence.elements)[1].as(BinaryOperatorExprSyntax.self)?.operator.text
        } else {
            operation = expression.as(InfixOperatorExprSyntax.self)?.operator.as(BinaryOperatorExprSyntax.self)?.operator.text
        }
        return operation.map { ["+=", "-=", "*=", "/=", "%="].contains($0) } ?? false
    }
}
