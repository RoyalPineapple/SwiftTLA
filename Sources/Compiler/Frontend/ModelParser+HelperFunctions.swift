import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

/// Each pure model helper becomes a formal operator definition.
///
/// A value parameter is a value parameter of the definition. A closure parameter is an operator parameter: the
/// body calls it as `value(item)`, and each call passes a `LAMBDA`, another helper's name or a closure parameter
/// of the enclosing helper. The type checker specialises the definition once for each call's argument types and
/// callbacks, as it does for any definition with operator parameters.
extension ParserSession {
    /// A helper's parameters, as its calls and its definition read them.
    struct HelperSignature {
        struct Parameter {
            /// The argument label a call writes, or nil for `_`.
            let label: String?
            let name: String
            /// The declared type of a value parameter, or the input types of a closure parameter.
            let types: [TypeSyntax]
            /// The number of values a closure parameter takes, or nil for a value parameter.
            let arity: Int?
            let shape: CompiledValueType?
            /// The Swift spelling of a value parameter's type, when it names no generic parameter of the helper.
            let typeName: String?
        }
        let name: String
        let isInstance: Bool
        let generics: Set<String>
        let parameters: [Parameter]
        let result: TypeSyntax
    }

    static func helperBodyRule(_ name: String) -> String {
        "Helper function '\(name)' must hold `let` declarations followed by one returned expression; "
            + "a helper cannot mutate, loop or have side effects." + " A leading local function may precede the let declarations."
    }

    static func helperResultRule(_ name: String) -> String {
        "Helper function '\(name)' must declare its result type, as in `-> Int`; the compiler does not infer a "
            + "helper's result, through recursion or otherwise."
    }

    /// Reads signatures and bodies for the legacy fixture parser before it reads the fixture's behavior.
    func helperDefinitions(_ helpers: ModelHelperFunctions) throws(SourceParseDiagnostic) -> [FormalOperatorDefinition] {
        try registerHelperSignatures(helpers)
        return try helperDefinitions(helpers, modelScope: .empty)
    }

    func registerHelperSignatures(_ helpers: ModelHelperFunctions, forStructModel: Bool = false) throws(SourceParseDiagnostic) {
        var signatures: [String: HelperSignature] = [:]
        var names = Set<String>()
        for helper in helpers.helpers {
            let signature = try helperSignature(helper.declaration, forStructModel: forStructModel)
            guard names.insert(signature.name).inserted else {
                throw SourceParseDiagnostic(message: "Two model helpers have the formal name '\(signature.name)'.",
                    source: helper.declaration.name)
            }
            signatures[helper.name] = signature
        }
        helperSignatures = signatures
    }

    func helperDefinitions(_ helpers: ModelHelperFunctions, modelScope: TypedFacadeScope)
        throws(SourceParseDiagnostic) -> [FormalOperatorDefinition] {
        let previousLibraryDependencies = helperLibraryDependencies
        defer { helperLibraryDependencies = previousLibraryDependencies }
        var libraryDependenciesByHelper: [String: Set<String>] = [:]
        var definitions: [FormalOperatorDefinition] = []
        for helper in helpers.helpers {
            guard let signature = helperSignatures[helper.name] else { continue }
            // A helper that uses a post-instance definition also needs to follow the instance.
            helperLibraryDependencies = Set(helper.callees.flatMap { libraryDependenciesByHelper[$0] ?? [] })
            definitions.append(try helperDefinition(helper, signature: signature, modelScope: modelScope))
            libraryDependenciesByHelper[helper.name] = helperLibraryDependencies
        }
        return definitions
    }

    private func helperSignature(_ declaration: FunctionDeclSyntax, forStructModel: Bool)
        throws(SourceParseDiagnostic) -> HelperSignature {
        let name = declaration.name.sourceIdentifierName
        guard let result = declaration.signature.returnClause?.type else {
            throw SourceParseDiagnostic(message: Self.helperResultRule(name), source: declaration.signature)
        }
        guard declaration.signature.effectSpecifiers == nil, declaration.body != nil else {
            throw SourceParseDiagnostic(message: Self.helperBodyRule(name), source: declaration.signature)
        }
        let generics = Set(declaration.genericParameterClause?.parameters.map(\.name.text) ?? [])
        var parameters: [HelperSignature.Parameter] = []
        for parameter in declaration.signature.parameterClause.parameters {
            let local = (parameter.secondName ?? parameter.firstName).sourceIdentifierName
            let label = parameter.firstName.tokenKind == .wildcard ? nil : parameter.firstName.sourceIdentifierName
            let rejection = SourceParseDiagnostic(
                message: "Helper function '\(name)' parameter '\(local)' must take a value, or a closure that takes values "
                    + "and returns a value, with no default.",
                source: parameter)
            guard parameter.ellipsis == nil, parameter.defaultValue == nil else { throw rejection }
            if let closure = HelperFunctionSyntax.closureType(parameter.type) {
                let result = closure.returnClause.type.trimmedDescription
                guard closure.effectSpecifiers == nil, result != "Void", result != "()",
                      closure.parameters.allSatisfy({ !$0.type.is(AttributedTypeSyntax.self)
                          && HelperFunctionSyntax.closureType($0.type) == nil }) else { throw rejection }
                parameters.append(.init(label: label, name: local, types: closure.parameters.map(\.type),
                    arity: closure.parameters.count, shape: nil, typeName: nil))
                continue
            }
            guard !parameter.type.is(AttributedTypeSyntax.self) else { throw rejection }
            let generic = parameter.type.tokens(viewMode: .sourceAccurate).contains { generics.contains($0.text) }
            parameters.append(.init(label: label, name: local, types: [parameter.type], arity: nil,
                shape: helperShape(parameter.type, generics: generics, bindings: [:]),
                typeName: generic ? nil : parameter.type.trimmedDescription))
        }
        let isInstance = forStructModel && !declaration.modifiers.contains { $0.name.text == "static" }
        let formalName = forStructModel ? try Self.structHelperName(declaration) : name
        return HelperSignature(name: formalName, isInstance: isInstance, generics: generics,
            parameters: parameters, result: result)
    }

    /// The shape of a helper's parameter type, with the helper's generic parameters bound where a call shows them.
    private func helperShape(_ type: TypeSyntax, generics: Set<String>,
                             bindings: [String: CompiledValueType]) -> CompiledValueType? {
        if let identifier = type.as(IdentifierTypeSyntax.self), generics.contains(identifier.name.text) {
            return bindings[identifier.name.text] ?? .unknown
        }
        if let array = type.as(ArrayTypeSyntax.self) {
            return .array(helperShape(array.element, generics: generics, bindings: bindings) ?? .unknown)
        }
        if let dictionary = type.as(DictionaryTypeSyntax.self) {
            return .dictionary(
                helperShape(dictionary.key, generics: generics, bindings: bindings) ?? .unknown,
                helperShape(dictionary.value, generics: generics, bindings: bindings) ?? .unknown
            )
        }
        guard type.tokens(viewMode: .sourceAccurate).contains(where: { generics.contains($0.text) }) else {
            return try? sourceTypeResolver.resolve(type)
        }
        guard let identifier = type.as(IdentifierTypeSyntax.self) else { return nil }
        switch identifier.name.text {
        case "Set", "ZeroBasedSequence":
            let syntax = identifier.genericArgumentClause?.arguments.first?.argument.as(TypeSyntax.self)
            let element = syntax.flatMap { helperShape($0, generics: generics, bindings: bindings) } ?? .unknown
            return identifier.name.text == "Set" ? .set(element) : .dictionary(.int, element)
        case "Dictionary": return .dictionary(.unknown, .unknown)
        default: return nil
        }
    }

    /// Binds the generic parameters that a value parameter's declared type shows in the argument's shape.
    private func bindGenerics(_ type: TypeSyntax, to shape: CompiledValueType?, generics: Set<String>,
                              into bindings: inout [String: CompiledValueType]) {
        guard let shape, shape != .unknown else { return }
        if let identifier = type.as(IdentifierTypeSyntax.self), generics.contains(identifier.name.text) {
            bindings[identifier.name.text] = bindings[identifier.name.text] ?? shape
        } else if let array = type.as(ArrayTypeSyntax.self), case .array(let element) = shape {
            bindGenerics(array.element, to: element, generics: generics, into: &bindings)
        } else if let dictionary = type.as(DictionaryTypeSyntax.self), case .dictionary(let key, let value) = shape {
            bindGenerics(dictionary.key, to: key, generics: generics, into: &bindings)
            bindGenerics(dictionary.value, to: value, generics: generics, into: &bindings)
        } else if let set = type.as(IdentifierTypeSyntax.self), set.name.text == "Set", case .set(let element) = shape,
                   let argument = set.genericArgumentClause?.arguments.first?.argument.as(TypeSyntax.self) {
            bindGenerics(argument, to: element, generics: generics, into: &bindings)
        }
    }

    private func helperDefinition(_ helper: ModelHelperFunctions.Helper,
                                  signature: HelperSignature, modelScope: TypedFacadeScope)
        throws(SourceParseDiagnostic) -> FormalOperatorDefinition {
        let name = signature.name
        guard let body = helper.declaration.body else {
            throw SourceParseDiagnostic(message: Self.helperBodyRule(name), source: helper.declaration)
        }
        var scope = signature.isInstance ? modelScope : .empty
        var parameters: [FormalParameter] = []
        for parameter in signature.parameters {
            let binder = signature.isInstance && parameter.arity == nil
                ? scope.binderName(for: parameter.name, in: helper.declaration, ordinal: parameters.count) : parameter.name
            if let arity = parameter.arity {
                scope = scope.extending(operatorParameter: parameter.name, arity: arity)
                parameters.append(.operator(binder, arity: arity))
            } else {
                scope = scope.extending(binding: parameter.name, to: .variable(binder), shape: parameter.shape)
                parameters.append(.value(binder, typeName: parameter.typeName))
            }
        }
        let resultType = helperShape(signature.result, generics: signature.generics, bindings: [:])
        let result: StateExpr
        if let local = body.statements.first?.item.as(FunctionDeclSyntax.self) {
            let (operation, localScope) = try decodeHelperLocalFunction(
                local, scope: scope, generics: signature.generics, helper: name)
            let suffix = CodeBlockItemListSyntax(body.statements.dropFirst())
            result = .letIn([operation], try decodeHelperBody(suffix, scope: localScope, helper: name, expectedType: resultType))
        } else {
            result = try decodeHelperBody(body.statements, scope: scope, helper: name, expectedType: resultType)
        }
        // The helper must follow its local callees and the instances it invokes.
        let dependencies = helper.callees.compactMap { helperSignatures[$0]?.name }
            + (helperLibraryDependencies ?? []).sorted()
        return FormalOperatorDefinition(name: name,
            parameters: parameters,
            body: result, dependencies: dependencies,
            declaredResultType: resultType.flatMap { $0.resolved ? $0 : nil }, evaluatesArgumentsEagerly: true)
    }

    /// The local operator takes one value. Higher-order operands remain in the outer helper's lexical scope.
    private func decodeHelperLocalFunction(
        _ local: FunctionDeclSyntax, scope: TypedFacadeScope, generics: Set<String>, helper: String
    ) throws(SourceParseDiagnostic) -> (LocalOperator, TypedFacadeScope) {
        let parameters = local.signature.parameterClause.parameters
        guard local.attributes.isEmpty, local.modifiers.isEmpty, local.genericParameterClause == nil, local.genericWhereClause == nil,
              local.signature.effectSpecifiers == nil, let result = local.signature.returnClause?.type,
              parameters.count == 1, let parameter = parameters.first, parameter.firstName.tokenKind == .wildcard,
              let name = parameter.secondName?.sourceIdentifierName, name != "_",
              parameter.ellipsis == nil, parameter.defaultValue == nil,
              HelperFunctionSyntax.closureType(parameter.type) == nil,
              !parameter.type.is(AttributedTypeSyntax.self), let body = local.body else {
            throw SourceParseDiagnostic(
                message: "A local helper needs one unlabeled value parameter, a result type and a body.", source: local)
        }
        let source = local.name.sourceIdentifierName
        let function = scope.binderName(for: source, in: local)
        let recursiveScope = scope.extending(recursiveOperator: source, named: function,
            resultShape: helperShape(result, generics: generics, bindings: [:]))
        let parameterName = recursiveScope.binderName(for: name, in: local, ordinal: 1)
        let localScope = recursiveScope.extending(binding: name, to: .variable(parameterName),
            shape: helperShape(parameter.type, generics: generics, bindings: [:]))
        let expression = try decodeHelperLocalBody(body, scope: localScope, helper: helper)
        return (LocalOperator(function, parameters: [parameterName], body: expression, evaluatesArgumentsEagerly: true), recursiveScope)
    }

    private func decodeHelperLocalBody(
        _ body: CodeBlockSyntax, scope: TypedFacadeScope, helper: String
    ) throws(SourceParseDiagnostic) -> StateExpr {
        guard let early = body.statements.first?.item.as(GuardStmtSyntax.self) else {
            return try decodeHelperBody(body.statements, scope: scope, helper: helper)
        }
        guard early.conditions.count == 1, let condition = early.conditions.first?.condition.as(ExprSyntax.self),
              early.body.statements.count == 1,
              let returned = early.body.statements.first?.item.as(ReturnStmtSyntax.self)?.expression else {
            throw SourceParseDiagnostic(
                message: "A local helper's leading guard needs one condition and a returned value in else.", source: early)
        }
        let predicate = try decodeHelperExpression(condition, scope: scope, helper: helper)
        let otherwise = try decodeHelperExpression(returned, scope: scope, helper: helper)
        let suffix = CodeBlockItemListSyntax(body.statements.dropFirst())
        return .ifThenElse(predicate, try decodeHelperBody(suffix, scope: scope, helper: helper), otherwise)
    }

    private func decodeHelperBody(
        _ statements: CodeBlockItemListSyntax, scope initialScope: TypedFacadeScope, helper name: String,
        expectedType: CompiledValueType? = nil
    ) throws(SourceParseDiagnostic) -> StateExpr {
        guard let last = statements.last else {
            throw SourceParseDiagnostic(message: Self.helperBodyRule(name), source: statements)
        }
        var scope = initialScope
        var lets: [(name: String, value: StateExpr)] = []
        for statement in statements.dropLast() {
            guard let declaration = statement.item.as(VariableDeclSyntax.self), declaration.bindingSpecifier.text == "let",
                  declaration.bindings.count == 1, let binding = declaration.bindings.first, binding.accessorBlock == nil,
                  let local = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
                  let initializer = binding.initializer?.value else {
                throw SourceParseDiagnostic(message: Self.helperBodyRule(name), source: statement)
            }
            let binder = authoredState.namesFieldsBare ? scope.binderName(for: local, in: binding) : local
            let arrayType = localArrayType(binding)
            let value = try decodeHelperExpression(initializer, scope: scope, helper: name, expectedType: arrayType)
            lets.append((binder, localArrayValue(value, type: arrayType, binding: binding)))
            scope = scope.extending(binding: local, to: .variable(binder), shape: arrayType ?? typedFacadeValueType(initializer, scope: scope))
        }
        let resultSyntax: ExprSyntax
        if let returned = last.item.as(ReturnStmtSyntax.self), let expression = returned.expression {
            resultSyntax = expression
        } else if statements.count == 1, case .expr(let expression) = last.item {
            resultSyntax = expression
        } else if statements.count == 1, let choice = last.item.as(ExpressionStmtSyntax.self)?.expression,
                  choice.is(SwitchExprSyntax.self) || choice.is(IfExprSyntax.self) {
            // A `switch` or `if` statement whose branches are single expressions is the helper's returned value.
            resultSyntax = choice
        } else {
            throw SourceParseDiagnostic(message: Self.helperBodyRule(name), source: last)
        }
        var result = try decodeHelperExpression(resultSyntax, scope: scope, helper: name, expectedType: expectedType)
        for binding in lets.reversed() { result = .swiftLetValue(binding.name, binding.value, result) }
        return result
    }

    private func decodeHelperExpression(_ syntax: ExprSyntax, scope: TypedFacadeScope,
                                        helper name: String, expectedType: CompiledValueType? = nil) throws(SourceParseDiagnostic) -> StateExpr {
        algorithmParseFailure = nil
        guard let value = decodeTypedFacadeValue(syntax, scope: scope, expectedType: expectedType) else {
            if let diagnostic = linkedLibraryDiagnostic { throw diagnostic }
            let reason = algorithmParseFailure.map { " " + $0 } ?? ""
            algorithmParseFailure = nil
            throw SourceParseDiagnostic(
                message: "Helper function '\(name)' uses an expression the model language does not support.\(reason)",
                source: syntax)
        }
        return value
    }

    // MARK: - Calls

    /// `name(arguments)` or `Self.name(arguments)` calls a helper. An unqualified name can also call a closure parameter.
    func decodeHelperFunctionCall(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> StateExpr? {
        guard !recordLinkedLibraryIssue(call, scope: scope) else { return nil }
        if let (library, function) = linkedLibraryFunction(call, scope: scope) {
            do {
                let signature = try helperSignature(function, forStructModel: false)
                guard let expression = decodeHelperApplication(call, signature: signature,
                    referenceName: "\(library)!\(signature.name)", scope: scope) else { return nil }
                helperLibraryDependencies?.insert(library)
                if reachedLibraryFunctions[library]?[signature.name] == nil {
                    reachedLibraryFunctions[library, default: [:]][signature.name] = call
                }
                return expression
            } catch {
                algorithmParseFailure = "\(library).\(function.name.sourceIdentifierName): \(error.message)"
                return nil
            }
        }
        if let reference = call.calledExpression.as(DeclReferenceExprSyntax.self),
           let parameter = scope.operatorParameter(for: reference) {
            guard call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
                  call.arguments.count == parameter.arity, call.arguments.allSatisfy({ $0.label == nil }) else { return nil }
            var values: [FormalCallArgument] = []
            for argument in call.arguments {
                guard let value = decodeTypedFacadeValue(argument.expression, scope: scope) else { return nil }
                values.append(.value(value))
            }
            return .operatorApplication(.reference(parameter.name, arity: parameter.arity), values)
        }
        guard let helper = modelHelper(namedBy: call.calledExpression, scope: scope) else { return nil }
        return decodeHelperApplication(call, signature: helper, referenceName: helper.name, scope: scope)
    }

    private func modelHelper(namedBy expression: ExprSyntax, scope: TypedFacadeScope) -> HelperSignature? {
        if let reference = ModelHelperFunctions.selfMember(in: expression) {
            guard let helper = helperSignatures[reference.baseName.sourceIdentifierName], !helper.isInstance else { return nil }
            return helper
        }
        if authoredState.namesFieldsBare, let reference = ModelHelperFunctions.instanceMember(in: expression) {
            guard let helper = helperSignatures[reference.baseName.sourceIdentifierName], helper.isInstance else { return nil }
            return helper
        }
        guard let name = expression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName,
              !scope.containsBinding(named: name) else { return nil }
        return helperSignatures[name]
    }

    func helperCallValueType(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> CompiledValueType? {
        guard let helper = modelHelper(namedBy: call.calledExpression, scope: scope) else { return nil }
        if helper.generics.isEmpty { return try? sourceTypeResolver.resolve(helper.result) }
        var bindings: [String: CompiledValueType] = [:]
        for (parameter, argument) in zip(helper.parameters, call.arguments) where parameter.arity == nil {
            guard let type = parameter.types.first else { continue }
            bindGenerics(type, to: typedFacadeValueType(argument.expression, scope: scope), generics: helper.generics, into: &bindings)
        }
        return helperShape(helper.result, generics: helper.generics, bindings: bindings)
    }

    private func decodeHelperApplication(
        _ call: FunctionCallExprSyntax, signature helper: HelperSignature,
        referenceName: String, scope: TypedFacadeScope
    ) -> StateExpr? {
        let name = referenceName
        var supplied: [(label: String?, expression: ExprSyntax, trailing: Bool)] = call.arguments.map {
            ($0.label?.text, $0.expression, false)
        }
        if let closure = call.trailingClosure { supplied.append((nil, ExprSyntax(closure), true)) }
        supplied += call.additionalTrailingClosures.map { ($0.label.text, ExprSyntax($0.closure), true) }
        guard supplied.count == helper.parameters.count else {
            algorithmParseFailure = algorithmParseFailure
                ?? "Helper function '\(name)' takes \(helper.parameters.count) arguments; the call supplies \(supplied.count)."
            return nil
        }
        var bindings: [String: CompiledValueType] = [:]
        for (parameter, argument) in zip(helper.parameters, supplied) where parameter.arity == nil {
            guard let type = parameter.types.first else { continue }
            bindGenerics(type, to: typedFacadeValueType(argument.expression, scope: scope), generics: helper.generics, into: &bindings)
        }
        var arguments: [FormalCallArgument] = []
        for (parameter, argument) in zip(helper.parameters, supplied) {
            guard argument.trailing || argument.label == parameter.label else { return nil }
            if let arity = parameter.arity {
                let shapes = parameter.types.map { helperShape($0, generics: helper.generics, bindings: bindings) }
                guard let callback = helperCallback(argument.expression, arity: arity, inputs: shapes, scope: scope) else {
                    algorithmParseFailure = algorithmParseFailure ?? "Helper function '\(name)' parameter '\(parameter.name)' "
                        + "takes a closure, a helper function or a closure parameter of the enclosing helper."
                    return nil
                }
                arguments.append(.operator(callback))
            } else {
                guard let value = decodeTypedFacadeValue(argument.expression, scope: scope) else { return nil }
                arguments.append(.value(value))
            }
        }
        return .operatorApplication(.reference(name, arity: helper.parameters.count), arguments)
    }

    /// The operator a call passes for a closure parameter: a `LAMBDA` from a closure, or the name of a helper or of a
    /// closure parameter of the enclosing helper.
    private func helperCallback(_ expression: ExprSyntax, arity: Int, inputs: [CompiledValueType?],
                                scope: TypedFacadeScope) -> FormalOperator? {
        if let reference = expression.as(DeclReferenceExprSyntax.self),
           let parameter = scope.operatorParameter(for: reference) {
            return parameter.arity == arity ? .reference(parameter.name, arity: arity) : nil
        }
        if let helper = modelHelper(namedBy: expression, scope: scope) {
            guard helper.parameters.count == arity, helper.parameters.allSatisfy({ $0.arity == nil }) else { return nil }
            return .reference(helper.name, arity: arity)
        }
        guard let closure = expression.as(ClosureExprSyntax.self) else { return nil }
        let names = closureParameterNames(in: closure)
        guard names.isEmpty || names.count == arity else { return nil }
        var bodyScope = scope
        var binders: [String] = []
        for index in 0..<arity {
            let source = names.isEmpty ? "$\(index)" : names[index]
            let binder = bodyScope.binderName(for: source, in: closure, ordinal: index)
            let shape = index < inputs.count ? inputs[index] : nil
            bodyScope = bodyScope.extending(binding: source, to: .variable(binder), shape: shape == .unknown ? nil : shape)
            binders.append(binder)
        }
        guard let (bodySyntax, resultScope) = scopedClosureResult(closure, scope: bodyScope),
              let body = decodeTypedFacadeValue(bodySyntax, scope: resultScope) else { return nil }
        return .lambda(FormalLambda(parameters: binders, body: body))
    }

    // MARK: - Iteration

    func decodeSequenceFold(_ call: FunctionCallExprSyntax, base: StateExpr, baseType: CompiledValueType?,
                            direction: SequenceFoldDirection, scope: TypedFacadeScope) -> StateExpr? {
        let closureArgument = call.trailingClosure ?? call.arguments.dropFirst().first?.expression.as(ClosureExprSyntax.self)
        guard case .array(let element) = baseType, let closure = closureArgument,
              call.arguments.count == (call.trailingClosure == nil ? 2 : 1), call.additionalTrailingClosures.isEmpty,
              let initialArgument = call.arguments.first, initialArgument.label == nil,
              let initial = decodeTypedFacadeValue(initialArgument.expression, scope: scope) else {
            algorithmParseFailure = algorithmParseFailure
                ?? "A sequence fold takes an initial value and a closure of two parameters, over an array."
            return nil
        }
        let names = closureParameterNames(in: closure)
        guard names.isEmpty || names.count == 2 else { return nil }
        let sources = names.isEmpty ? ["$0", "$1"] : names
        let resultType = typedFacadeValueType(initialArgument.expression, scope: scope)
        let elementType = element == .unknown ? nil : element
        let first = scope.binderName(for: sources[0], in: closure, ordinal: 0)
        var bodyScope = scope.extending(binding: sources[0], to: .variable(first),
            shape: direction == .left ? resultType : elementType)
        let second = bodyScope.binderName(for: sources[1], in: closure, ordinal: 1)
        bodyScope = bodyScope.extending(binding: sources[1], to: .variable(second),
            shape: direction == .left ? elementType : resultType)
        guard let (bodySyntax, resultScope) = scopedClosureResult(closure, scope: bodyScope),
              let body = decodeTypedFacadeValue(bodySyntax, scope: resultScope) else { return nil }
        return .sequenceFold(direction, base, initial: initial, first: first, second: second, body: body)
    }
}

extension TLASpec {
    /// Registers helpers before explicit formal definitions and rejects shared names.
    mutating func addHelperDefinitions(_ definitions: [FormalOperatorDefinition],
                                       declarations: ModelHelperFunctions) throws(SourceParseDiagnostic) {
        for (definition, helper) in zip(definitions, declarations.helpers)
        where formalOperatorDefinitions.contains(where: { $0.name == definition.name }) {
            throw SourceParseDiagnostic(
                message: "Helper function '\(definition.name)' has the name of a FormalDefinition. Rename one of them.",
                source: helper.declaration.name)
        }
        formalOperatorDefinitions = definitions + formalOperatorDefinitions
    }
}
