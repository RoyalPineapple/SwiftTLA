import SwiftSyntax
import SwiftTLACheckedModel

extension ExprReader {
    func mapSum(_ call: FunctionCallExprSyntax, _ scope: inout Scope) throws(Refusal) -> Expr? {
        let name = call.calledExpression.trimmedDescription
        guard name == "SwiftTLA.sum" || name == "sum" && scope.functions("sum").isEmpty else { return nil }
        guard call.arguments.count == 2, let first = call.arguments.first, first.label == nil,
            let second = call.arguments.last, second.label?.text == "over", call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty
        else { throw refuse(call, "Write `sum(map, over: keys)` with a set of keys.") }
        let map = try read(first.expression, &scope)
        let keys = try read(second.expression, &scope, expecting: map.type.mapTypes.map { .set($0.key) })
        return try apply(.mapSum, [map, keys], call, span(call))
    }

    func fold(_ call: FunctionCallExprSyntax, array: Expr, left: Bool, _ scope: inout Scope) throws(Refusal) -> Expr {
        func argument(_ expression: ExprSyntax) -> String? {
            if let prefix = expression.as(PrefixOperatorExprSyntax.self), prefix.operator.text == "!" {
                return prefix.expression.as(DeclReferenceExprSyntax.self)?.baseName.text
            }
            return expression.as(DeclReferenceExprSyntax.self)?.baseName.text
        }
        func supported(_ expression: ExprSyntax, names: [String]) -> Bool {
            let inputs = Set(names).subtracting(["_"])
            if let result = argument(expression) { return inputs.contains(result) }
            guard let binary = expression.as(InfixOperatorExprSyntax.self), binary.operator.is(BinaryOperatorExprSyntax.self) else {
                return false
            }
            let operands = [binary.leftOperand, binary.rightOperand]
            return operands.allSatisfy { argument($0) != nil || $0.is(IntegerLiteralExprSyntax.self) }
                && Set(operands.compactMap(argument)) == inputs
        }
        let form = "Give the fold an initial value and return one argument or combine the two arguments with one binary operation."
        guard let initial = call.arguments.first, initial.label == nil, call.additionalTrailingClosures.isEmpty,
            call.arguments.count == (call.trailingClosure == nil ? 2 : 1), call.arguments.last?.label == nil,
            let closure = call.trailingClosure ?? call.arguments.last?.expression.as(ClosureExprSyntax.self),
            let names = Self.twoParameters(closure),
            closure.statements.count == 1, let statement = closure.statements.first,
            let expression = statement.item.as(ExprSyntax.self) ?? statement.item.as(ReturnStmtSyntax.self)?.expression,
            left || supported(expression, names: names)
        else { throw refuse(call, form) }
        let at = span(call)
        let seed = try read(initial.expression, &scope)
        let input = left ? try apply(.arrayReversed, [array], call, at) : array
        let id = HelperID(scope.nextHelper)
        let slot = scope.specializations.generated.count
        scope.specializations.generated.append(.init(node: closure.leftBrace))
        let captures = left ? foldCaptures(closure, excluding: names, in: scope) : []
        let parameters: [Model.Helper.Parameter] = [
            .init(name: Name("items"), type: input.type), .init(name: Name("seed"), type: seed.type)
        ] + captures.enumerated().map { index, capture in
            .init(name: Name(capture.name, tla: "captured\(index)"), type: capture.value.type)
        }
        let value = try scope.reserving(parameters.map { $0.name.tla ?? $0.name.swift }) { (inner: inout Scope) throws(Refusal) in
            if !left { return try foldBody(input.type, seed: seed.type, closure: closure, id: id, left: false, scope: &inner) }
            // The first two parameters belong to the recursive operator. Only the
            // closure's explicit inputs and captures are visible to the Swift body.
            let inputs = [("", input.type), ("", seed.type)] + captures.map { ($0.name, $0.value.type) }
            return try inner.specialized(parameters: inputs, forwarded: inner.forwarded, closure: true) { (body: inout Scope) throws(Refusal) in
                try foldBody(input.type, seed: seed.type, closure: closure, id: id, left: true,
                    captures: captures.map(\.value.type), scope: &body)
            }
        }
        let name = Name("SwiftSequenceFold\(slot)")
        scope.specializations.generated[slot].helper = .init(name: name, parameters: parameters, value: value, span: at)
        return .call(id, [input, seed] + captures.map(\.value), result: seed.type, at: at)
    }

    /// Lift caller bindings into parameters. Reads of model fields stay reads of
    /// that state, while a same-named local must keep its value at the call site.
    private func foldCaptures(
        _ closure: ClosureExprSyntax, excluding names: [String], in scope: Scope
    ) -> [(name: String, value: Expr)] {
        var seen = Set(names)
        var captures: [(String, Expr)] = []
        for token in closure.statements.tokens(viewMode: .sourceAccurate) {
            guard let reference = token.parent?.as(DeclReferenceExprSyntax.self),
                reference.parent?.as(MemberAccessExprSyntax.self)?.declName != reference,
                seen.insert(token.text).inserted, let value = scope.reference(token.text, at: span(reference)) else { continue }
            switch value.kind {
            case .local, .parameter: captures.append((token.text, value))
            default: break
            }
        }
        return captures
    }
}
