import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport
import enum SwiftTLAGateCore.Gate

extension ParserSession {
    /// `position == .step` for a single process and `position[member] == .step` for a family, or `!=`. `.finished` is the
    /// location after the process function returns.
    func decodeProcessPositionComparison(
        _ operation: String, _ left: ExprSyntax, _ right: ExprSyntax, scope: TypedFacadeScope
    ) -> StateExpr? {
        guard operation == "==" || operation == "!=", let process = structProcess else { return nil }
        func standing(_ position: ExprSyntax) -> StateExpr? {
            func isPosition(_ expression: ExprSyntax) -> Bool {
                if let field = Gate.explicitField(expression) { return field.sourceIdentifierName == "position" }
                guard let reference = expression.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil else { return false }
                return reference.baseName.sourceIdentifierName == "position" && !scope.containsBinding(named: "position")
            }
            if process.checked.family == nil { return isPosition(position) ? .programCounter : nil }
            guard let subscripted = position.as(SubscriptCallExprSyntax.self), isPosition(subscripted.calledExpression),
                  subscripted.trailingClosure == nil, subscripted.additionalTrailingClosures.isEmpty,
                  subscripted.arguments.count == 1, let argument = subscripted.arguments.first, argument.label == nil,
                  let member = decodeTypedFacadeValue(argument.expression, scope: scope) else { return nil }
            return .functionApply(.programCounter, member)
        }
        func at(_ position: ExprSyntax, _ label: ExprSyntax) -> StateExpr? {
            let positions = process.checked.positions
            guard let member = label.as(MemberAccessExprSyntax.self), member.declName.argumentNames == nil,
                  member.base == nil || (member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == positions.name
                      && !scope.containsBinding(named: positions.name)),
                  let index = positions.emptyCaseIndex(named: member.declName.baseName.text),
                  let counter = standing(position) else { return nil }
            let algorithm = process.checked.formalName
            if index == process.plan.turns.count {
                let done = CompilerControlSymbol.done.rawValue
                return .equal(counter, .controlLocation(.init(owner: .generated(algorithm: algorithm, purpose: done), sourceName: done)))
            }
            // Different procedures can use the same formal label. The checked
            // turn identifies its owner even when the spelling is ambiguous.
            let turn = process.plan.turns[index]
            let owner: ControlOwner
            if let frame = turn.frame {
                owner = .procedure(algorithm: algorithm, name: frame.procedure)
            } else if let parameter = process.parameter {
                guard let type = try? sourceTypeResolver.resolve(parameter.type) else { return nil }
                owner = .process(algorithm: algorithm, ordinal: 0, typeName: type.swiftType)
            } else {
                owner = .sequential(algorithm: algorithm)
            }
            return .equal(counter, .controlLocation(.init(owner: owner, sourceName: turn.sourceLabel)))
        }
        guard let comparison = at(left, right) ?? at(right, left) else { return nil }
        return operation == "==" ? comparison : .not(comparison)
    }
}
