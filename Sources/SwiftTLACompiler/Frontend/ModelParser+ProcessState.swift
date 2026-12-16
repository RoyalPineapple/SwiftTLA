import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

extension ParserSession {
    static func processFairnessOperation(
        _ property: StructModelSyntax.CheckingProperty, primitives: ModelPrimitiveBindings
    ) throws(SourceParseDiagnostic) -> (FunctionCallExprSyntax, String)? {
        guard property.role == .fairness,
              let call = singleExpression(in: property.body)?.as(FunctionCallExprSyntax.self),
              let operation = try primitives.fairnessOperation(in: call)?.baseName.text,
              ["weakForEachProcess", "strongForEachProcess"].contains(operation) else { return nil }
        return (call, operation)
    }

    func processFairness(_ model: StructModelSyntax)
        throws(SourceParseDiagnostic) -> (AlgorithmFairness, [AlgorithmLabelModel]) {
        let primitives = ModelPrimitiveBindings(model: model.model)
        var declarations: [(property: StructModelSyntax.CheckingProperty, call: FunctionCallExprSyntax, rule: String)] = []
        for property in model.properties {
            if let (call, rule) = try Self.processFairnessOperation(property, primitives: primitives) {
                declarations.append((property, call, rule))
            }
        }
        guard let (property, call, rule) = declarations.first else { return (.none, []) }
        guard declarations.count == 1, property.parameters.isEmpty,
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              call.arguments.count == 1, let argument = call.arguments.first,
              argument.label?.text == "excluding", let array = argument.expression.as(ArrayExprSyntax.self) else {
            throw SourceParseDiagnostic(message: "Declare one .weakForEachProcess(excluding:) or .strongForEachProcess(excluding:) property.",
                source: property.declaration)
        }
        var excluded: [AlgorithmLabelModel] = []
        for element in array.elements {
            guard let member = element.expression.as(MemberAccessExprSyntax.self),
                  member.base == nil, member.declName.argumentNames == nil,
                  let turn = model.actions.first(where: { $0.isProcessTurn && $0.swiftName == member.declName.baseName.sourceIdentifierName }) else {
                throw SourceParseDiagnostic(message: "Exclude an awaited turn of this process.", source: element)
            }
            let label = AlgorithmLabelModel(name: turn.formalName)
            guard !excluded.contains(label) else {
                throw SourceParseDiagnostic(message: "Exclude each process turn only once.", source: element)
            }
            excluded.append(label)
        }
        return (rule == "strongForEachProcess" ? .strong : .weak, excluded)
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
