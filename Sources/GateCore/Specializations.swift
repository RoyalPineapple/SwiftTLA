import SwiftSyntax
import SwiftTLACheckedModel
import SwiftTLAFormalStrings

/// A static call supplies concrete Swift types or a named function. Each checked body
/// gets its own operator, with the original argument labels and types checked at the call.
struct Specializations {
    struct Generated {
        let node: TokenSyntax
        var helper: Model.Helper?
    }

    var templates: [String: FunctionDeclSyntax] = [:]
    var active: Set<String> = []
    var counts: [String: Int] = [:]
    var generated: [Generated] = []

    mutating func declare(_ function: FunctionDeclSyntax, owner: String?, reader: ExprReader) throws(Refusal) {
        let name = (owner.map { $0 + "." } ?? "") + function.name.text
        guard function.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) }),
            function.signature.effectSpecifiers == nil, function.genericWhereClause == nil, function.body != nil,
            function.signature.returnClause != nil, templates[name] == nil else {
            throw reader.refuse(function.name, "Write a generic helper as a static function with a unique name and a result type.")
        }
        if let generics = function.genericParameterClause {
            for parameter in generics.parameters {
                let name = parameter.name.text
                guard parameter.attributes.isEmpty, parameter.specifier == nil,
                    parameter.inheritedType.map({ $0.as(IdentifierTypeSyntax.self)?.name.text == "Hashable" }) ?? true,
                    !["Bool", "Int", "String", "FormalString"].contains(name), reader.enums[name] == nil, reader.records[name] == nil else {
                    throw reader.refuse(parameter, "Use a fresh type parameter, optionally constrained to Hashable.")
                }
            }
        }
        for parameter in function.signature.parameterClause.parameters {
            guard parameter.attributes.isEmpty, parameter.ellipsis == nil, parameter.defaultValue == nil,
                parameter.modifiers.isEmpty, (parameter.secondName ?? parameter.firstName).text != "_" else {
                throw reader.refuse(parameter, "A generic helper takes named parameters without defaults.")
            }
        }
        templates[name] = function
    }
}

extension ExprReader {
    func specialize(
        _ function: FunctionDeclSyntax, name: String, at call: FunctionCallExprSyntax, scope: inout Scope
    ) throws(Refusal) -> Expr {
        let parameters = function.signature.parameterClause.parameters
        let labels = parameters.map { $0.firstName.text == "_" ? nil : $0.firstName.text }
        let trailing = call.trailingClosure
        let ordinary = trailing == nil ? labels[...] : labels.dropLast()
        guard let body = function.body?.statements, let resultSyntax = function.signature.returnClause?.type,
            call.additionalTrailingClosures.isEmpty, call.arguments.map({ $0.label?.text }).elementsEqual(ordinary),
            trailing == nil || parameters.last?.type.is(FunctionTypeSyntax.self) == true else {
            throw refuse(call, "Pass each argument of `\(name)` with its declared label.")
        }
        let arguments = call.arguments.map(\.expression) + (trailing.map { [ExprSyntax($0)] } ?? [])
        let generics = Set(function.genericParameterClause?.parameters.map { $0.name.text } ?? [])
        var bindings: [String: ModelType] = [:]
        var inputs: [(name: String, type: ModelType)] = []
        var values: [Expr] = []
        var functions: [(String, FunctionTypeSyntax, ExprSyntax)] = []
        for (parameter, argument) in zip(parameters, arguments) {
            let label = (parameter.secondName ?? parameter.firstName).text
            if let signature = parameter.type.as(FunctionTypeSyntax.self) {
                functions.append((label, signature, argument))
                continue
            }
            let value = try read(argument, &scope)
            try infer(parameter.type, from: value.type, generics: generics, bindings: &bindings)
            inputs.append((label, value.type))
            values.append(value)
        }
        guard scope.specializations.active.insert(name).inserted else { throw refuse(call, "A generic helper cannot call itself.") }
        defer { scope.specializations.active.remove(name) }
        let ordinal = scope.specializations.counts[name, default: 0] + 1
        scope.specializations.counts[name] = ordinal
        let suffix = ordinal == 1 ? "" : "_\(ordinal)"
        let qualified = name.contains(".") ? DeclarationNames.tlaDeclarationStem(name.split(separator: ".").joined(separator: "_")) : nil
        let formal = try ModelReader.rename(function.attributes, self) ?? qualified
        let operatorName = Name(name + suffix, tla: formal.map { $0 + suffix })
        // A forwarding array fold translates its trailing closure inside the recursive operator.
        let arrayFold = functions.count == 1 && inputs.count == 2 && {
            if case .array = inputs[0].type { return true }
            return false
        }()
        var forwarded = try specializeClosures(arrayFold ? [] : functions, of: operatorName, generics: generics, bindings: &bindings, scope: &scope)
        guard bindings.keys.count == generics.count else { throw refuse(call, "The argument types do not determine every type of `\(name)`.") }
        var reader = self
        reader.aliases.merge(bindings) { _, concrete in concrete }
        let types = TypeReader(expressions: reader)
        let result = try types.read(resultSyntax)
        var fold: (String, ClosureExprSyntax)?
        for (label, signature, argument) in functions where forwarded[label] == nil {
            guard signature.effectSpecifiers == nil else { throw refuse(signature, "Pass a synchronous, nonthrowing function.") }
            var arguments: [ModelType] = []
            for part in signature.parameters { arguments.append(try types.read(part.type)) }
            let output = try types.read(signature.returnClause.type)
            if let closure = argument.as(ClosureExprSyntax.self), functions.count == 1, inputs.count == 2,
                case .array(let element) = inputs[0].type, inputs[1].type == result,
                arguments == [element, result], output == result {
                fold = (label, closure)
                continue
            }
            guard let reference = argument.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil,
                !scope.localFunctions.contains(where: { $0.function.name == reference.baseName.text }) else {
                throw refuse(argument, "Pass a named model function.")
            }
            let candidates = scope.functions(reference.baseName.text).filter { $0.1.types == arguments && $0.1.result == output }
            guard candidates.count == 1, let target = candidates.first else {
                throw refuse(argument, "Pass a model function with the declared parameter and result types.")
            }
            forwarded[label] = (target.0, .init(name: label, labels: arguments.map { _ in nil }, types: arguments, result: output))
        }

        let id = HelperID(scope.nextHelper)
        let slot = scope.specializations.generated.count
        scope.specializations.generated.append(.init(node: function.name))
        let expression: Expr
        if let (combine, closure) = fold {
            expression = try scope.reserving(inputs.map(\.name)) { (inner: inout Scope) throws(Refusal) in
                try specializedFold(body: body, parameters: inputs, combine: combine, closure: closure, id: id, scope: &inner)
            }
        } else {
            let saved = scope.library
            scope.library = name.lastIndex(of: ".").map { String(name[..<$0]) }
            defer { scope.library = saved }
            expression = try scope.specialized(parameters: inputs, forwarded: forwarded) { (inner: inout Scope) throws(Refusal) in
                try LocalFunctions.value(of: body, at: function.name, name: operatorName, result: result, reader: reader, scope: &inner)
            }
        }
        let actual = inputs.map { Model.Helper.Parameter(name: Name($0.name), type: $0.type) }
        scope.specializations.generated[slot].helper = .init(name: operatorName, parameters: actual, value: expression,
            span: span(function.name))
        return .call(id, values, result: result, at: span(call))
    }

    /// Infer through the declared collection shape. All occurrences of a type parameter agree.
    func infer(
        _ type: TypeSyntax, from actual: ModelType, generics: Set<String>, bindings: inout [String: ModelType]
    ) throws(Refusal) {
        if let array = type.as(ArrayTypeSyntax.self), case .array(let element) = actual {
            return try infer(array.element, from: element, generics: generics, bindings: &bindings)
        }
        if let dictionary = type.as(DictionaryTypeSyntax.self), case .dictionary(let key, let value) = actual {
            try infer(dictionary.key, from: key, generics: generics, bindings: &bindings)
            return try infer(dictionary.value, from: value, generics: generics, bindings: &bindings)
        }
        if let named = type.as(IdentifierTypeSyntax.self) {
            let name = named.name.text
            if let argument = named.genericArgumentClause?.arguments, argument.count == 1,
                case .type(let nested)? = argument.first?.argument {
                switch (name, actual) {
                case ("Set", .set(let element)), ("Array", .array(let element)), ("ZeroBasedSequence", .dictionary(.int, let element)):
                    return try infer(nested, from: element, generics: generics, bindings: &bindings)
                default: break
                }
            }
            if named.genericArgumentClause == nil, generics.contains(name) {
                guard bindings[name].map({ $0 == actual }) ?? true else { throw refuse(type, "Every `\(name)` must have the same type.") }
                bindings[name] = actual
                return
            }
        }
        guard try TypeReader(expressions: self).read(type) == actual else {
            throw refuse(type, "The concrete argument has type \(actual).")
        }
    }
}
