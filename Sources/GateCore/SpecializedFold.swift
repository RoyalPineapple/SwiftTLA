import SwiftSyntax
import SwiftTLACheckedModel

extension ExprReader {
    /// A forwarding wrapper for foldRight is checked as an ordinary recursive operator.
    /// Bind the suffix result before calling the closure, including when its value is unused.
    func specializedFold(
        body: CodeBlockItemListSyntax, parameters: [(name: String, type: ModelType)], combine: String,
        closure: ClosureExprSyntax, id: HelperID, scope: inout Scope
    ) throws(Refusal) -> Expr {
        guard Self.forwardsFold(body, parameters.map(\.name), combine) else {
            throw refuse(closure, "Forward the two arguments of a right fold to the supplied closure, in order.")
        }
        return try foldBody(parameters[0].type, seed: parameters[1].type, closure: closure, id: id, left: false, scope: &scope)
    }

    /// The caller reverses a left fold's sequence. Each suffix then gives the accumulator
    /// immediately before its head was visited, and the closure receives that value first.
    func foldBody(
        _ array: ModelType, seed result: ModelType, closure: ClosureExprSyntax, id: HelperID, left: Bool,
        captures: [ModelType] = [], scope: inout Scope
    ) throws(Refusal) -> Expr {
        guard let element = array.element, let names = Self.twoParameters(closure) else {
            throw refuse(closure, "Give the fold two distinct closure parameters.")
        }
        let body = closure.statements
        let at = span(body)
        let values = Expr.parameter(ParameterID(0), array, at: at)
        let seed = Expr.parameter(ParameterID(1), result, at: at)
        let count = try apply(.arrayCount, [values], body, at)
        let empty = try apply(.equal, [count, .int(0, at: at)], body, at)
        let head = try apply(.arraySubscript, [values, .int(0, at: at)], body, at)
        let tail = try apply(.arrayDroppingFirst, [values], body, at)
        let environment = captures.enumerated().map { Expr.parameter(ParameterID($0.offset + 2), $0.element, at: at) }
        let suffix = Expr.call(id, [tail, seed] + environment, result: result, at: at)
        let first = scope.locals.count
        let step = try scope.block { (inner: inout Scope) throws(Refusal) -> Expr in
            let item = inner.bind(names[left ? 1 : 0], element, at: span(closure))
            let accumulated = inner.bind(names[left ? 0 : 1], result, at: span(closure))
            let value = try HelperReader(expressions: self).value(of: closure.statements, &inner, giving: result, at: closure)
            guard !value.usesCaller(before: first, captures: captures.count) else {
                throw refuse(closure, "Use only the fold arguments and model members in this closure.")
            }
            return .binding(item, value: head, body: .binding(accumulated, value: suffix, body: value, at: at), at: at)
        }
        return try malformed(body) { () throws(Expr.Malformed) in try .conditional(empty, seed, step, at: at) }
    }

    static func twoParameters(_ closure: ClosureExprSyntax) -> [String]? {
        guard let signature = closure.signature else { return ["$0", "$1"] }
        guard signature.capture == nil, case .simpleInput(let parameters) = signature.parameterClause,
            parameters.count == 2 else { return nil }
        let names = parameters.map { $0.name.text }
        return names[0] == names[1] ? nil : names
    }

    private static func forwardsFold(_ body: CodeBlockItemListSyntax, _ parameters: [String], _ combine: String) -> Bool {
        func expression(_ items: CodeBlockItemListSyntax) -> FunctionCallExprSyntax? {
            guard items.count == 1, let statement = items.first else { return nil }
            let value = statement.item.as(ExprSyntax.self) ?? statement.item.as(ReturnStmtSyntax.self)?.expression
            return value?.as(FunctionCallExprSyntax.self)
        }
        guard let call = expression(body), let member = call.calledExpression.as(MemberAccessExprSyntax.self),
            member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == parameters[0], member.declName.baseName.text == "foldRight",
            call.arguments.count == 1, let seed = call.arguments.first, seed.label == nil,
            seed.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == parameters[1],
            let closure = call.trailingClosure, call.additionalTrailingClosures.isEmpty, let names = twoParameters(closure),
            let use = expression(closure.statements), use.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == combine,
            use.arguments.allSatisfy({ $0.label == nil }), use.trailingClosure == nil, use.additionalTrailingClosures.isEmpty else { return false }
        return use.arguments.map { $0.expression.as(DeclReferenceExprSyntax.self)?.baseName.text } == names.map(Optional.some)
    }
}

private extension Expr {
    /// A specialized closure is independent of the calling expression's binders.
    func usesCaller(before first: Int, captures: Int) -> Bool {
        switch kind {
        case .parameter(let id): return !(2..<(2 + captures)).contains(id.index)
        case .local(let local): return local.index < first
        default: return children.contains { $0.usesCaller(before: first, captures: captures) }
        }
    }
}
