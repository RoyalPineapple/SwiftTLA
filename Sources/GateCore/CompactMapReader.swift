import SwiftSyntax
import SwiftTLACheckedModel

extension ExprReader {
    /// Each closure invocation contributes zero or one element. Flattening
    /// keeps order and repetitions for arrays, and takes the union for sets.
    func compactMap(
        _ call: FunctionCallExprSyntax, over collection: Expr, _ closure: ClosureExprSyntax, _ scope: inout Scope,
        element: ModelType?
    ) throws(Refusal) -> Expr {
        guard call.arguments.count == (call.trailingClosure == nil ? 1 : 0), call.arguments.first?.label == nil,
            call.additionalTrailingClosures.isEmpty, let input = collection.type.element else {
            throw refuse(call, "Give `compactMap` one closure over a collection.")
        }
        let name = try closureParameter(closure)
        let at = span(call)
        var output = element.map(ModelType.optional)
        if let annotation = closure.signature?.returnClause?.type {
            output = try TypeReader(expressions: self).read(annotation)
        }
        let set: Bool = if case .set = collection.type { true } else { false }
        return try scope.block { (inner: inout Scope) throws(Refusal) in
            let id = inner.bind(name, input, at: span(closure))
            let value = try HelperReader(expressions: self).value(of: closure.statements, &inner, giving: output, at: closure)
            guard case .optional(let member) = value.type else {
                throw refuse(closure, "Give `compactMap` a closure returning an optional value.")
            }
            return try malformed(call) { () throws(Expr.Malformed) in
                let body = try contribution(value, of: member, set: set, &inner)
                let groups = try Expr.mapped(id, over: collection, body: body, at: at)
                return try .apply(set ? .setFlatten : .arrayFlatten, [groups], at: at)
            }
        }
    }

    /// Keep a payload projection inside its case arm. A general optional
    /// expression is evaluated once, even if it can trap.
    private func contribution(_ value: Expr, of member: ModelType, set: Bool, _ scope: inout Scope) throws(Expr.Malformed) -> Expr {
        let at = value.span
        func group(_ items: [Expr]) throws(Expr.Malformed) -> Expr {
            try set ? .setLiteral(items, of: member, at: at) : .arrayLiteral(items, of: member, at: at)
        }
        switch value.kind {
        case .none: return try group([])
        case .apply(.optionalSome, let parts): return try group(parts)
        case .binding(let id, let held, let body):
            return .binding(id, value: held, body: try contribution(body, of: member, set: set, &scope), at: at)
        case .conditional(let test, let yes, let no):
            let present = try contribution(yes, of: member, set: set, &scope)
            let other = try contribution(no, of: member, set: set, &scope)
            return try .conditional(test, present, other, at: at)
        default:
            let id = scope.bind("candidate", value.type, at: at)
            let item = Expr.local(id, value.type, at: at)
            let missing = try Expr.apply(.optionalIsNil, [item], at: at)
            let one = try group([.apply(.optionalUnwrap, [item], at: at)])
            let body = try Expr.conditional(missing, group([]), one, at: at)
            return .binding(id, value: value, body: body, at: at)
        }
    }
}
