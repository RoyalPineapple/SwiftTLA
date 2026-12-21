import SwiftSyntax
import SwiftTLACheckedModel
import SwiftTLAFormalStrings

extension ExprReader {
    /// Resolve closures whose inputs are known first. A mapping closure can
    /// determine a type used by a combining closure earlier in the argument list.
    func specializeClosures(
        _ functions: [(String, FunctionTypeSyntax, ExprSyntax)], of parent: Name, generics: Set<String>,
        bindings: inout [String: ModelType], scope: inout Scope
    ) throws(Refusal) -> [String: (HelperID, Scope.Helper)] {
        var pending = functions.filter { $0.2.is(ClosureExprSyntax.self) }
        var result: [String: (HelperID, Scope.Helper)] = [:]
        while !pending.isEmpty {
            var reader = self
            reader.aliases.merge(bindings) { _, concrete in concrete }
            let types = TypeReader(expressions: reader)
            guard let index = pending.firstIndex(where: { item in
                item.1.parameters.allSatisfy { (try? types.read($0.type)) != nil }
            }) else {
                throw refuse(pending[0].2, "The argument types do not determine the inputs of this closure.")
            }
            let (label, signature, argument) = pending.remove(at: index)
            guard let closure = argument.as(ClosureExprSyntax.self), signature.effectSpecifiers == nil else {
                throw refuse(argument, "Pass a synchronous, nonthrowing closure.")
            }
            var arguments: [ModelType] = []
            for part in signature.parameters { arguments.append(try types.read(part.type)) }
            let expected = try? types.read(signature.returnClause.type)
            let formal = DeclarationNames.tlaDeclarationStem((parent.tla ?? parent.swift) + "_" + label)
            let name = Name(parent.swift + "." + label, tla: formal)
            let (id, value) = try closureHelper(closure, arguments, expected: expected, name: name, scope: &scope)
            try infer(signature.returnClause.type, from: value.type, generics: generics, bindings: &bindings)
            result[label] = (id, .init(name: label, labels: arguments.map { _ in nil }, types: arguments, result: value.type))
        }
        return result
    }

    private func closureHelper(
        _ closure: ClosureExprSyntax, _ arguments: [ModelType], expected: ModelType?, name: Name, scope: inout Scope
    ) throws(Refusal) -> (HelperID, Expr) {
        let names: [String]
        if let signature = closure.signature {
            guard signature.capture == nil, signature.effectSpecifiers == nil, signature.returnClause == nil,
                case .simpleInput(let parameters) = signature.parameterClause, parameters.count == arguments.count else {
                throw refuse(signature, "Give each closure argument a name, without a capture list.")
            }
            names = parameters.map { $0.name.text }
        } else {
            names = arguments.indices.map { "$\($0)" }
        }
        let parameters = arguments.indices.map { index in
            Model.Helper.Parameter(name: Name(names[index], tla: "argument\(index)"), type: arguments[index])
        }
        let inputs = arguments.indices.map { (names[$0], arguments[$0]) }
        let value = try scope.reserving(parameters.compactMap(\.name.tla)) { (inner: inout Scope) throws(Refusal) in
            try inner.specialized(parameters: inputs, forwarded: [:], closure: true) { (body: inout Scope) throws(Refusal) in
                try HelperReader(expressions: self).value(of: closure.statements, &body, giving: expected, at: closure)
            }
        }
        let id = HelperID(scope.nextHelper)
        let helper = Model.Helper(name: name, parameters: parameters, value: value, span: span(closure))
        scope.specializations.generated.append(.init(node: closure.leftBrace, helper: helper))
        return (id, value)
    }
}
