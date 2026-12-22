import SwiftSyntax
import SwiftTLA

extension ParserSession {
    /// A `TotalMap` initializer, read as the function it makes, the same function a dictionary built by
    /// `Dictionary(uniqueKeysWithValues: keys.map { k in (k, value) })` is:
    ///
    /// - `TotalMap(keys: keys) { k in value }` and `TotalMap(keys: keys, repeating: value)`: `[k \in keys |-> value]`.
    /// - `TotalMap { k in value }` and `TotalMap(repeating: value)`, whose keys are every case of a finite enum key.
    ///
    /// The key and value types come from the written generic arguments, else from `expectedType`, else from the
    /// keys and the value. With `typeOnly`, the value is not read and the result's value is `nil`.
    func totalMapConstructor(
        _ expression: ExprSyntax, scope: TypedFacadeScope, expectedType: CompiledValueType?, typeOnly: Bool = false
    ) -> (value: StateExpr?, type: CompiledValueType)? {
        guard decodesHelperBody, let call = expression.as(FunctionCallExprSyntax.self),
              call.additionalTrailingClosures.isEmpty else { return nil }
        let generic = call.calledExpression.as(GenericSpecializationExprSyntax.self)
        guard let path = Self.sourceTypePath(generic?.expression ?? call.calledExpression),
              path == ["TotalMap"] || path == ["SwiftTLA", "TotalMap"],
              collectionOwnerIsUnbound(path, scope: scope) else { return nil }
        var expectedKey: CompiledValueType?, expectedValue: CompiledValueType?
        if case .dictionary(let key, let value)? = generic.flatMap({ try? sourceTypeResolver.resolve($0.trimmedDescription) })
            ?? expectedType {
            (expectedKey, expectedValue) = (key, value)
        }

        var arguments = Array(call.arguments)
        var closure = call.trailingClosure
        if closure == nil, let last = arguments.last, last.label == nil, let explicit = last.expression.as(ClosureExprSyntax.self) {
            closure = explicit
            arguments.removeLast()
        }
        let domain: StateExpr, keyType: CompiledValueType
        if let keys = arguments.first, keys.label?.text == "keys" {
            guard let input = choiceDomain(keys.expression, scope: scope) else { return nil }
            (domain, keyType) = (input.domain, expectedKey ?? input.element)
            arguments.removeFirst()
        } else {
            // A `CaseIterable` key: every case of the key's finite enum.
            guard let key = expectedKey, let name = key.enumerationType,
                  let definition = enumDefinition(named: name), definition.isFiniteDomain else { return nil }
            (domain, keyType) = (.setLiteral(definition.finiteValues.map(StateExpr.value)), key)
        }

        if let closure {
            guard arguments.isEmpty, let body = Self.singleExpression(in: closure.statements) else { return nil }
            let parameters = closureParameterNames(in: closure)
            guard parameters.count == 1 || closure.signature?.parameterClause == nil else { return nil }
            // The body names its own binders: a body that is one `Set(array)` call would take the same name.
            let binder = structuralBinderName(.expression, of: closure)
            let inner = scope.extending(binding: parameters.first ?? "$0", to: .variable(binder), shape: keyType)
            guard let valueType = expectedValue ?? typedFacadeValueType(body, scope: inner) else { return nil }
            if typeOnly { return (nil, .dictionary(keyType, valueType)) }
            guard let value = decodeTypedFacadeValue(body, scope: inner, expectedType: valueType) else { return nil }
            return (.functionLiteral(domain, binder, value), .dictionary(keyType, valueType))
        }
        guard arguments.count == 1, let repeated = arguments.first, repeated.label?.text == "repeating",
              let valueType = expectedValue ?? typedFacadeValueType(repeated.expression, scope: scope) else { return nil }
        if typeOnly { return (nil, .dictionary(keyType, valueType)) }
        guard let value = decodeTypedFacadeValue(repeated.expression, scope: scope, expectedType: valueType) else { return nil }
        return (.functionLiteral(domain, structuralBinderName(.expression, of: call), value), .dictionary(keyType, valueType))
    }
}
