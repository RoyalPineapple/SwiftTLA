import SwiftSyntax
import SwiftTLACheckedModel

extension ExprReader {
    /// Resolve a fixed set of keys once. A closure runs once per distinct key, while
    /// `repeating:` evaluates its argument once even when the map has no keys.
    func totalMap(_ call: FunctionCallExprSyntax, _ scope: inout Scope, expecting: ModelType?) throws(Refusal) -> Expr? {
        let specialized = call.calledExpression.as(GenericSpecializationExprSyntax.self)
        let callee = specialized?.expression ?? call.calledExpression
        guard ["TotalMap", "SwiftTLA.TotalMap"].contains(callee.trimmedDescription) else { return nil }
        guard call.additionalTrailingClosures.isEmpty else { throw refuse(call, "A `TotalMap` takes one value per key.") }
        var wanted = expecting
        if case .optional(let wrapped) = wanted { wanted = wrapped }
        if let specialized {
            wanted = try TypeReader(expressions: self).totalMap(specialized.genericArgumentClause, at: specialized)
        }
        let types = wanted?.mapTypes
        let at = span(call)
        var args = Array(call.arguments)
        var closure = call.trailingClosure
        if closure == nil, let last = args.last, last.label == nil, let explicit = last.expression.as(ClosureExprSyntax.self) {
            closure = explicit
            args.removeLast()
        }
        if closure == nil, args.count == 1, let entries = args.first, entries.label == nil {
            let input = try read(entries.expression, &scope, expecting: types.map { .dictionary($0.key, $0.value) })
            return try apply(.fixedDomain, [input], call, at)
        }
        let keys: Expr
        if let first = args.first, first.label?.text == "keys" {
            keys = try collection(first.expression, &scope, element: types?.key)
            args.removeFirst()
        } else {
            guard case .enumeration(let key)? = types?.key, enums[key.name]?.isCaseIterable == true, !key.tagged else {
                throw refuse(call, "Give the keys with `TotalMap(keys: ...)` or use a `CaseIterable` enum as the key type.")
            }
            keys = try apply(.arrayElements, [.allCases(key, at: at)], call, at)
        }
        guard case .set(let key) = keys.type, types == nil || types?.key == key else {
            throw refuse(call, "Give a range, set or array of keys of the map's key type.")
        }
        if let closure, args.isEmpty {
            return try scope.block { (inner: inout Scope) throws(Refusal) in
                let (id, value) = try transform(closure, input: key, output: types?.value, &inner)
                return try fixedMap(id, keys, value, at: call)
            }
        }
        guard closure == nil, args.count == 1, let repeated = args.first, repeated.label?.text == "repeating" else {
            throw refuse(call, "Write `TotalMap(keys: keys) { key in value }` or `TotalMap(keys: keys, repeating: value)`.")
        }
        let value = try read(repeated.expression, &scope, expecting: types?.value)
        guard types == nil || types?.value == value.type else { throw refuse(repeated, "Give a value of the map's value type.") }
        return try scope.block { (inner: inout Scope) throws(Refusal) in
            let id = inner.bind("key", key, at: at)
            let held = inner.bind("repeated", value.type, at: at)
            let map = try fixedMap(id, keys, .local(held, value.type, at: at), at: call)
            return Expr.binding(held, value: value, body: map, at: at)
        }
    }

    /// Keep the domain and bind the closure's argument to the value at each key.
    func mapValues(
        _ receiver: Expr, _ closure: ClosureExprSyntax, _ scope: inout Scope, at call: FunctionCallExprSyntax, expecting: ModelType?
    ) throws(Refusal) -> Expr {
        guard case .totalMap(let key, let value) = receiver.type, call.additionalTrailingClosures.isEmpty,
            call.trailingClosure == nil || call.arguments.isEmpty else { throw refuse(call, "Use one closure with `mapValues`.") }
        let at = span(call)
        return try scope.block { (inner: inout Scope) throws(Refusal) in
            let (id, body) = try transform(closure, input: value, output: expecting?.mapTypes?.value, &inner)
            let source = inner.bind("source", receiver.type, at: at)
            let map = Expr.local(source, receiver.type, at: at)
            let keys = try apply(.dictKeys, [map], call, at)
            let index = inner.bind("key", key, at: at)
            let item = try apply(.dictValue, [map, .local(index, key, at: at)], call, at)
            let new = try fixedMap(index, keys, .binding(id, value: item, body: body, at: at), at: call)
            return Expr.binding(source, value: receiver, body: new, at: at)
        }
    }

    private func fixedMap(_ key: LocalID, _ keys: Expr, _ value: Expr, at call: FunctionCallExprSyntax) throws(Refusal) -> Expr {
        let at = span(call)
        return try malformed(call) { () throws(Expr.Malformed) in
            try .apply(.fixedDomain, [.dictionaryFrom(key, over: keys, value: value, at: at)], at: at)
        }
    }

    private func transform(
        _ closure: ClosureExprSyntax, input: ModelType, output: ModelType?, _ scope: inout Scope
    ) throws(Refusal) -> (LocalID, Expr) {
        var name = "$0"
        if let signature = closure.signature {
            if let capture = signature.capture {
                throw refuse(capture, "A `TotalMap` closure has no capture list. Give the value a name before the closure.")
            }
            guard case .simpleInput(let parameters) = signature.parameterClause, parameters.count == 1, let only = parameters.first else {
                throw refuse(signature, "The closure takes one parameter, written `name in`.")
            }
            name = only.name.text
        }
        guard closure.statements.count == 1, let item = closure.statements.first,
            let body = item.item.as(ExprSyntax.self) ?? item.item.as(ReturnStmtSyntax.self)?.expression else {
            throw refuse(closure, "The closure is one expression in the subset.")
        }
        let id = scope.bind(name, input, at: span(closure))
        let value = try read(body, &scope, expecting: output)
        guard output == nil || output == value.type else { throw refuse(body, "Give a value of the map's value type.") }
        return (id, value)
    }
}
