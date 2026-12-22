import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport
import enum SwiftTLAGateCore.Gate

extension ParserSession {
    /// `position == .step` for a single process and `position[member] == .step` for a family, or `!=`. With several
    /// processes, `position.name == .step` and `position.name[member] == .step`. `.finished` is the location after the
    /// process function returns.
    func decodeProcessPositionComparison(
        _ operation: String, _ left: ExprSyntax, _ right: ExprSyntax, scope: TypedFacadeScope
    ) -> StateExpr? {
        guard operation == "==" || operation == "!=", !structProcesses.isEmpty else { return nil }
        func isPosition(_ expression: ExprSyntax) -> Bool {
            if let field = Gate.explicitField(expression) { return field.sourceIdentifierName == "position" }
            guard let reference = expression.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil else { return false }
            return reference.baseName.sourceIdentifierName == "position" && !scope.containsBinding(named: "position")
        }
        /// The process whose position `expression` reads, with or without its member, and the counter that holds it.
        func reading(_ expression: ExprSyntax) -> (process: StructModelSyntax.ProcessMethod, counter: StateExpr)? {
            var whole = expression
            if let subscripted = expression.as(SubscriptCallExprSyntax.self) { whole = subscripted.calledExpression }
            guard structProcesses.count > 1 else {
                return isPosition(whole) ? (structProcesses[0], .programCounter) : nil
            }
            guard let member = whole.as(MemberAccessExprSyntax.self), let base = member.base, isPosition(base),
                  member.declName.argumentNames == nil,
                  let process = structProcesses.first(where: {
                      $0.function.name.sourceIdentifierName == member.declName.baseName.sourceIdentifierName
                  }) else { return nil }
            return (process, .variable(AlgorithmLowerer.counterName(ofProcess: process.checked.formalName)))
        }
        func matches(_ position: ExprSyntax, _ location: StateExpr, counter: StateExpr, family: Bool) -> StateExpr? {
            if !family { return position.is(SubscriptCallExprSyntax.self) ? nil : .equal(counter, location) }
            guard let subscripted = position.as(SubscriptCallExprSyntax.self),
                  subscripted.trailingClosure == nil, subscripted.additionalTrailingClosures.isEmpty,
                  subscripted.arguments.count == 1, let argument = subscripted.arguments.first, argument.label == nil,
                  let member = decodeTypedFacadeValue(argument.expression, scope: scope) else { return nil }
            // The Swift subscript is optional. A missing participant cannot match a location.
            let binder = scope.binderName(for: "_", in: subscripted)
            let key = StateExpr.variable(binder)
            return .swiftLetValue(binder, member, .and(.in(key, .domain(counter)),
                .equal(.functionApply(counter, key), location)))
        }
        func at(_ position: ExprSyntax, _ label: ExprSyntax) -> StateExpr? {
            guard let (process, counter) = reading(position) else { return nil }
            let positions = process.checked.positions
            guard let member = label.as(MemberAccessExprSyntax.self), member.declName.argumentNames == nil,
                  member.base == nil || (member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == positions.name
                      && !scope.containsBinding(named: positions.name)),
                  let index = positions.emptyCaseIndex(named: member.declName.baseName.text) else { return nil }
            let algorithm = process.checked.formalName
            let family = process.checked.family != nil
            if index == process.plan.turns.count {
                let done = CompilerControlSymbol.done.rawValue
                let owner = ControlOwner.generated(algorithm: algorithm, purpose: done)
                return matches(position, .controlLocation(.init(owner: owner, sourceName: done)), counter: counter, family: family)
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
            return matches(position, .controlLocation(.init(owner: owner, sourceName: turn.sourceLabel)), counter: counter,
                family: family)
        }
        guard let comparison = at(left, right) ?? at(right, left) else { return nil }
        return operation == "==" ? comparison : .not(comparison)
    }
}
