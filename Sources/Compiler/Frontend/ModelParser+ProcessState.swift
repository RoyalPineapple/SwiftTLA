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
        func matches(_ position: ExprSyntax, _ location: StateExpr) -> StateExpr? {
            func isPosition(_ expression: ExprSyntax) -> Bool {
                if let field = Gate.explicitField(expression) { return field.sourceIdentifierName == "position" }
                guard let reference = expression.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil else { return false }
                return reference.baseName.sourceIdentifierName == "position" && !scope.containsBinding(named: "position")
            }
            if process.checked.family == nil { return isPosition(position) ? .equal(.programCounter, location) : nil }
            guard let subscripted = position.as(SubscriptCallExprSyntax.self), isPosition(subscripted.calledExpression),
                  subscripted.trailingClosure == nil, subscripted.additionalTrailingClosures.isEmpty,
                  subscripted.arguments.count == 1, let argument = subscripted.arguments.first, argument.label == nil,
                  let member = decodeTypedFacadeValue(argument.expression, scope: scope) else { return nil }
            // The Swift subscript is optional. A missing participant cannot match a location.
            let binder = scope.binderName(for: "_", in: subscripted)
            let key = StateExpr.variable(binder)
            return .swiftLetValue(binder, member, .and(.in(key, .domain(.programCounter)),
                .equal(.functionApply(.programCounter, key), location)))
        }
        func at(_ position: ExprSyntax, _ label: ExprSyntax) -> StateExpr? {
            let positions = process.checked.positions
            guard let member = label.as(MemberAccessExprSyntax.self), member.declName.argumentNames == nil,
                  member.base == nil || (member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == positions.name
                      && !scope.containsBinding(named: positions.name)),
                  let index = positions.emptyCaseIndex(named: member.declName.baseName.text) else { return nil }
            let algorithm = process.checked.formalName
            if index == process.plan.turns.count {
                let done = CompilerControlSymbol.done.rawValue
                let owner = ControlOwner.generated(algorithm: algorithm, purpose: done)
                return matches(position, .controlLocation(.init(owner: owner, sourceName: done)))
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
            return matches(position, .controlLocation(.init(owner: owner, sourceName: turn.sourceLabel)))
        }
        guard let comparison = at(left, right) ?? at(right, left) else { return nil }
        return operation == "==" ? comparison : .not(comparison)
    }
}
