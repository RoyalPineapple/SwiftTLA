import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension ParserSession {
    /// `fairness:` on a family's `@Process`: one obligation per member over its turns, without the excluded ones.
    func processFairness(_ process: StructModelSyntax.ProcessMethod, model: StructModelSyntax)
        throws(SourceParseDiagnostic) -> (AlgorithmFairness, [AlgorithmLabelModel]) {
        guard let fairness = process.fairness else { return (.none, []) }
        var excluded: [AlgorithmLabelModel] = []
        for turn in fairness.excluded {
            guard let action = model.actions.first(where: {
                $0.isProcessTurn && $0.swiftName == turn.declName.baseName.sourceIdentifierName
            }) else {
                throw SourceParseDiagnostic(message: "Exclude an awaited turn of this process.", source: turn)
            }
            let label = AlgorithmLabelModel(name: action.formalName)
            guard !excluded.contains(label) else {
                throw SourceParseDiagnostic(message: "Exclude each process turn only once.", source: turn)
            }
            excluded.append(label)
        }
        return (fairness.strong ? .strong : .weak, excluded)
    }

    func decodeProcessFinished(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> StateExpr? {
        guard let reference = call.calledExpression.as(DeclReferenceExprSyntax.self),
              reference.baseName.text == "isFinished", reference.argumentNames == nil,
              !scope.containsBinding(named: "isFinished"),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              call.arguments.count == 1, let argument = call.arguments.first, argument.label?.text == "of",
              let family = structActions.first(where: { $0.isProcessTurn && !$0.parameters.isEmpty }),
              let idType = family.parameters.first?.type, let type = try? sourceTypeResolver.resolve(idType),
              typedFacadeValueType(argument.expression, scope: scope) == type,
              let id = decodeTypedFacadeValue(argument.expression, scope: scope) else { return nil }
        return .equal(.functionApply(.programCounter, id), .controlLocation(.done))
    }

    func decodeProcessPositionComparison(
        _ operation: String, _ left: ExprSyntax, _ right: ExprSyntax, scope: TypedFacadeScope
    ) -> StateExpr? {
        guard operation == "==" || operation == "!=" else { return nil }
        func at(_ position: ExprSyntax, _ label: ExprSyntax) -> StateExpr? {
            guard let call = position.as(FunctionCallExprSyntax.self),
                  let reference = call.calledExpression.as(DeclReferenceExprSyntax.self),
                  reference.baseName.text == "position", reference.argumentNames == nil,
                  call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
                  call.arguments.count == 1, let argument = call.arguments.first, argument.label?.text == "of",
                  let member = label.as(MemberAccessExprSyntax.self), member.declName.argumentNames == nil,
                  member.base == nil || member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Position",
                  let turn = structActions.first(where: { $0.isProcessTurn && $0.swiftName == member.declName.baseName.sourceIdentifierName }),
                  let process = decodeTypedFacadeValue(argument.expression, scope: scope) else { return nil }
            return .equal(.functionApply(.programCounter, process), .controlLocation(.init(turn.formalName)))
        }
        guard let comparison = at(left, right) ?? at(right, left) else { return nil }
        return operation == "==" ? comparison : .not(comparison)
    }
}
