import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension ParserSession {
    /// `@Fair` on a family's `@Process`: one obligation per member over its turns, without the `@Unfair` ones.
    /// The struct reader has already rejected `@Unfair` anywhere but on a step of a fair family.
    func processFairness(_ process: StructModelSyntax.ProcessMethod, model: StructModelSyntax)
        -> (AlgorithmFairness, [AlgorithmLabelModel]) {
        guard let fairness = process.fairness else { return (.none, []) }
        let unfair = model.actions.filter {
            $0.isProcessTurn && StructModelSyntax.attribute(named: "Unfair", in: $0.function.attributes) != nil
        }
        return (fairness.strong ? .strong : .weak, unfair.map { AlgorithmLabelModel(name: $0.formalName) })
    }

    /// `position == .step` for a single process and `position[member] == .step` for a family, or `!=`. `.finished` is the
    /// location after the process function returns.
    func decodeProcessPositionComparison(
        _ operation: String, _ left: ExprSyntax, _ right: ExprSyntax, scope: TypedFacadeScope
    ) -> StateExpr? {
        guard operation == "==" || operation == "!=", !scope.containsBinding(named: "position") else { return nil }
        func standing(_ position: ExprSyntax) -> StateExpr? {
            func isPosition(_ expression: ExprSyntax) -> Bool {
                guard let reference = expression.as(DeclReferenceExprSyntax.self) else { return false }
                return reference.baseName.text == "position" && reference.argumentNames == nil
            }
            // A step of a family takes the member as its parameter; a step of a single process takes none.
            guard let step = structActions.first(where: \.isProcessTurn) else { return nil }
            if step.parameters.isEmpty { return isPosition(position) ? .programCounter : nil }
            guard let subscripted = position.as(SubscriptCallExprSyntax.self), isPosition(subscripted.calledExpression),
                  subscripted.trailingClosure == nil, subscripted.additionalTrailingClosures.isEmpty,
                  subscripted.arguments.count == 1, let argument = subscripted.arguments.first, argument.label == nil,
                  let member = decodeTypedFacadeValue(argument.expression, scope: scope) else { return nil }
            return .functionApply(.programCounter, member)
        }
        func at(_ position: ExprSyntax, _ label: ExprSyntax) -> StateExpr? {
            guard let member = label.as(MemberAccessExprSyntax.self), member.declName.argumentNames == nil,
                  member.base == nil || member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Position",
                  let counter = standing(position) else { return nil }
            let name = member.declName.baseName.sourceIdentifierName
            if name == "finished" { return .equal(counter, .controlLocation(.done)) }
            guard let turn = structActions.first(where: { $0.isProcessTurn && $0.swiftName == name }) else { return nil }
            return .equal(counter, .controlLocation(.init(turn.formalName)))
        }
        guard let comparison = at(left, right) ?? at(right, left) else { return nil }
        return operation == "==" ? comparison : .not(comparison)
    }
}
