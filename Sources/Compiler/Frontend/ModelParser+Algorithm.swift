import enum SwiftTLAGateCore.Gate
import SwiftTLA
import SwiftTLACompilerSupport
import SwiftSyntax

extension ParserSession {
    private func rejectUnknownStatement(_ call: FunctionCallExprSyntax) {
        guard algorithmSourceDiagnostic == nil else { return }
        let callee = call.calledExpression
        guard let reference = callee.as(DeclReferenceExprSyntax.self)
            ?? callee.as(GenericSpecializationExprSyntax.self)?.expression.as(DeclReferenceExprSyntax.self) else { return }
        let name = reference.baseName.sourceIdentifierName
        let text = call.trimmedDescription
        algorithmSourceDiagnostic = .init(
            code: .unsupportedLanguageConstruct,
            message: "Model statement '\(name)' is not supported.",
            source: text,
            sourcePath: ["turn", name],
            sourceSpan: .init(location: .utf8Offset(call.positionAfterSkippingLeadingTrivia.utf8Offset), utf8Length: text.utf8.count),
            expected: "a supported model statement",
            actual: "unknown model statement '\(name)'",
            nextSafeAction: "Write the turn using supported Swift statements or move shared calculations into a pure helper method."
        )
    }

    /// Arrays and fixed-arity tuples share a formal representation. Keep the array type declared by Swift even
    /// when a local is initialized by an expression rather than a literal.
    func localArrayType(_ binding: PatternBindingSyntax) -> CompiledValueType? {
        guard let type = binding.typeAnnotation?.type, let resolved = try? sourceTypeResolver.resolve(type),
              case .array = resolved else { return nil }
        return resolved
    }

    func localArrayValue(_ expression: StateExpr, type: CompiledValueType?, binding: PatternBindingSyntax) -> StateExpr {
        guard type != nil, let annotation = binding.typeAnnotation,
              let shape = try? sourceTypeResolver.formalShape(for: annotation.type.trimmedDescription),
              shape.isSupported else { return expression }
        if case .value(.tuple(let values)) = expression {
            return .assertView(.tupleLiteral(values.map(StateExpr.value)), shape)
        }
        return .assertView(expression, shape)
    }

    func parseEffectCall(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> TransitionEffectCall? {
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              let receiver = member.base?.as(DeclReferenceExprSyntax.self),
              receiver.baseName.sourceIdentifierName == effectBinding, !scope.containsBinding(named: effectBinding),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
        let name = member.declName.baseName.sourceIdentifierName
        var fields: [StateRecordExpression.Field] = []
        var types: [CompiledFieldType] = []
        // An unlabeled value is `value0`, `value1`, ..., as the gate and the `@Outputs` expansion name it.
        for (index, argument) in call.arguments.enumerated() {
            let label = argument.label?.sourceIdentifierName ?? "value\(index)"
            let value: StateExpr
            let type: CompiledValueType
            // The attached declaration has no access to the peer enum. Swift supplies the argument
            // type at the call. The formal value of an empty sequence or map is the empty function.
            if argument.expression.is(NilLiteralExprSyntax.self) {
                value = .value(.string("none"))
                type = .string
            } else if argument.expression.as(ArrayExprSyntax.self)?.elements.isEmpty == true
                || argument.expression.as(DictionaryExprSyntax.self)?.content.is(TokenSyntax.self) == true {
                value = .tupleLiteral([])
                type = .tuple([])
            } else {
                guard let expression = decodeTypedFacadeValue(argument.expression, scope: scope),
                      let resolved = typedFacadeValueType(argument.expression, scope: scope) else { return nil }
                value = expression
                type = resolved
            }
            fields.append(.init(name: label, value: value))
            types.append(.init(name: label, type: type))
        }
        let payload = types.isEmpty ? CompiledValueType.tuple([]) : .record(types.sorted { $0.name < $1.name })
        let message = CompiledValueType.record([.init(name: name, type: payload)])
        if !outputCases.contains(message) { outputCases.append(message) }
        return TransitionEffectCall(name, fields: fields)
    }

    /// `lastOutputs == [.name(...), ...]` in a claim: what the move into the state said, in order.
    func effectObservation(_ expression: ExprSyntax, scope: TypedFacadeScope) -> StateExpr? {
        guard let effectBinding, !scope.containsBinding(named: "lastOutputs") else { return nil }
        let parts: (ExprSyntax, String, ExprSyntax)
        if let infix = expression.as(InfixOperatorExprSyntax.self), let op = infix.operator.as(BinaryOperatorExprSyntax.self) {
            parts = (infix.leftOperand, op.operator.text, infix.rightOperand)
        } else if let sequence = expression.as(SequenceExprSyntax.self), sequence.elements.count == 3,
                  let op = sequence.elements.dropFirst().first?.as(BinaryOperatorExprSyntax.self) {
            parts = (sequence.elements.first!, op.operator.text, sequence.elements.last!)
        } else {
            return nil
        }
        guard ["==", "!="].contains(parts.1), parts.0.as(DeclReferenceExprSyntax.self)?.baseName.text == "lastOutputs",
              let list = parts.2.as(ArrayExprSyntax.self) else { return nil }
        var values: [StateExpr] = []
        for element in list.elements {
            // `.name(...)` is read as the call `outputs.name(...)` would be.
            let said: ExprSyntax = element.expression.as(FunctionCallExprSyntax.self)?.calledExpression ?? element.expression
            guard let member = said.as(MemberAccessExprSyntax.self), member.base == nil else { return nil }
            let call = element.expression.as(FunctionCallExprSyntax.self)
            let written: ExprSyntax = "\(raw: effectBinding).\(member.declName)(\(call?.arguments ?? []))"
            guard let rewritten = written.as(FunctionCallExprSyntax.self),
                  let output = parseEffectCall(rewritten, scope: scope) else { return nil }
            values.append(output.value)
        }
        let equal = StateExpr.equal(.variable(TransitionEffectCall.root), .tupleLiteral(values))
        return parts.1 == "==" ? equal : .notEqual(.variable(TransitionEffectCall.root), .tupleLiteral(values))
    }

    private enum AlgorithmStatementParse {
        case complete(AlgorithmStatementModel)
        case inlineStatements([AlgorithmStatementModel])
        case body(CodeBlockItemListSyntax, TypedFacadeScope, finish: ([AlgorithmStatementModel]) -> AlgorithmStatementParse?)
    }

    struct StructActionHelpers {
        let scope: TypedFacadeScope
        let methods: [String: [FunctionDeclSyntax]]
        let primitives: ModelPrimitiveBindings
    }

    private struct AlgorithmParseBlock {
        var iterator: [CodeBlockItemSyntax].Iterator
        var scope: TypedFacadeScope
        var parsed: [AlgorithmStatementModel] = []
        /// A `let` binds the rest of its block: to one value, or to each element of a `#oneOf` source.
        var bindings: [(prefix: [AlgorithmStatementModel], name: String, value: StateExpr, chooses: Bool)] = []
        var statement: CodeBlockItemSyntax?
        let finish: (([AlgorithmStatementModel]) -> AlgorithmStatementParse?)?
        let helperName: String?

        init(_ statements: some Sequence<CodeBlockItemSyntax>, scope: TypedFacadeScope,
             helperName: String? = nil,
             finish: (([AlgorithmStatementModel]) -> AlgorithmStatementParse?)? = nil) {
            iterator = Array(statements).makeIterator()
            self.scope = scope
            self.finish = finish
            self.helperName = helperName
        }

        mutating func completeBindings() {
            while var binding = bindings.popLast() {
                binding.prefix.append(binding.chooses
                    ? .with(variable: binding.name, source: binding.value, parsed)
                    : .letBinding(variable: .local(binding.name), value: binding.value, parsed))
                parsed = binding.prefix
            }
        }
    }

    func parseAlgorithmStatements(
        _ statements: some Sequence<CodeBlockItemSyntax>,
        scope: TypedFacadeScope,
        helpers: StructActionHelpers,
        ending: ((TypedFacadeScope) -> [AlgorithmStatementModel]?)? = nil
    ) -> [AlgorithmStatementModel]? {
        var block = AlgorithmParseBlock(statements, scope: scope)
        var parents: [AlgorithmParseBlock] = []
        var next: AlgorithmStatementParse?

        func fail(_ block: AlgorithmParseBlock) -> [AlgorithmStatementModel]? {
            algorithmFailureSite = algorithmFailureSite ?? block.statement
            if algorithmParseFailure == nil, let statement = block.statement {
                algorithmParseFailure = "This statement could not be decoded: '\(statement.trimmedDescription)'."
            }
            return nil
        }

        // A body suspends its parent until both the body and its lexical LETs are complete.
        while true {
            if let pending = next {
                next = nil
                switch pending {
                case .complete(let parsed): block.parsed.append(parsed)
                case .inlineStatements(let parsed): block.parsed += parsed
                case .body(let statements, let scope, let finish):
                    parents.append(block)
                    block = AlgorithmParseBlock(statements, scope: scope, finish: finish)
                }
                continue
            }
            guard let statement = block.iterator.next() else {
                if parents.isEmpty, let ending {
                    guard let tail = ending(block.scope) else { return fail(block) }
                    block.parsed += tail
                }
                block.completeBindings()
                guard let finish = block.finish else { return block.parsed }
                let parsed = block.parsed
                block = parents.removeLast()
                guard let resumed = finish(parsed) else { return fail(block) }
                next = resumed
                continue
            }
            block.statement = statement
            if case .decl(let declaration) = statement.item,
               let variable = declaration.as(VariableDeclSyntax.self) {
                guard variable.bindingSpecifier.text == "let" else {
                    rejectActionStatement(variable, "A step has no mutable local: declare it with `let`, "
                        + "or keep the value in a State field.")
                    return fail(block)
                }
                let saved = structuralBinderName(.statement, of: variable)
                do {
                    if let choice = try parseChoiceLet(variable, scope: block.scope, primitives: helpers.primitives) {
                        block.bindings.append((block.parsed, saved, choice.source, true))
                        block.parsed = []
                        block.scope = block.scope.extending(binding: choice.name, to: .variable(saved), shape: choice.shape,
                            dependsOnChoice: true)
                        continue
                    }
                } catch {
                    algorithmSourceDiagnostic = error
                    return fail(block)
                }
                guard let binding = parseFormalLet(variable, scope: block.scope) else {
                    rejectRemovedValue(variable, scope: block.scope)
                    return fail(block)
                }
                block.bindings.append((block.parsed, saved, binding.value, false))
                block.parsed = []
                block.scope = block.scope.extending(binding: binding.name, to: .variable(saved), shape: binding.shape,
                    dependsOnChoice: block.scope.dependsOnChoice(binding.value))
                continue
            }
            let expression: ExprSyntax
            switch statement.item {
            case .expr(let item): expression = item
            case .stmt(let item):
                if let wrapped = item.as(ExpressionStmtSyntax.self) {
                    expression = wrapped.expression
                } else {
                    if item.is(ForStmtSyntax.self) || item.is(WhileStmtSyntax.self) || item.is(RepeatStmtSyntax.self) {
                        rejectActionStatement(item, "A step is one atomic transition and has no loop: "
                            + "write the state it reaches with a collection expression, or split the loop into steps.")
                    }
                    return fail(block)
                }
            default: return fail(block)
            }
            if let choice = expression.as(IfExprSyntax.self) {
                guard let parsed = planIfStatement(choice, scope: block.scope, primitives: helpers.primitives)
                else { return fail(block) }
                next = parsed
                continue
            }
            if let choice = expression.as(SwitchExprSyntax.self) {
                guard let parsed = planSwitchStatement(choice, scope: block.scope) else { return fail(block) }
                next = parsed
                continue
            }
            let awaited = expression.as(AwaitExprSyntax.self)
            guard let call = (awaited?.expression ?? expression).as(FunctionCallExprSyntax.self) else {
                guard let update = parseArithmeticAssignment(expression, scope: block.scope)
                    ?? parsePlainAssignment(expression, scope: block.scope)
                else { return fail(block) }
                block.parsed.append(update)
                continue
            }
            if let awaited {
                rejectActionStatement(awaited, "A step runs at once. Await steps and procedures only in a process or a procedure.")
                return fail(block)
            }
            if let effect = parseEffectCall(call, scope: block.scope) {
                block.parsed.append(effect.append)
                continue
            }
            // A helper that only reads cannot stand in for `assert` or `#when`: the primitive check below refuses the name.
            let primitive = ModelPrimitive.when.call(in: call.calledExpression) ?? ModelPrimitive.assert.call(in: call.calledExpression)
            if let name = Self.instanceMethodName(call.calledExpression), let methods = helpers.methods[name],
               primitive == nil || methods.contains(where: { $0.modifiers.contains { $0.name.tokenKind == .keyword(.mutating) } }) {
                if call.calledExpression.is(DeclReferenceExprSyntax.self), block.scope.containsBinding(named: name) {
                    rejectActionStatement(call, "The local '\(name)' shadows this model's helper. Qualify the call with self.")
                    return fail(block)
                }
                if block.helperName == name || parents.contains(where: { $0.helperName == name }) {
                    rejectActionStatement(call, "The helper '\(name)' recurses. A step helper cannot call itself directly or indirectly.")
                    return fail(block)
                }
                guard let helper = planStructHelperCall(call, named: name, methods: methods,
                    caller: block.scope, model: helpers.scope) else { return fail(block) }
                parents.append(block)
                block = helper
                continue
            }
            if let reference = ModelPrimitive.when.call(in: call.calledExpression)
                ?? ModelPrimitive.assert.call(in: call.calledExpression) {
                do {
                    try helpers.primitives.validate(reference, at: call.calledExpression,
                        lexical: block.scope.containsBinding(named: reference.lookupName))
                } catch {
                    algorithmSourceDiagnostic = error
                    return fail(block)
                }
                // `#when` may carry a reason, text for the application with no formal meaning; `assert` takes one argument.
                let written = reference.primitive == .when
                    ? Gate.whenCondition(call.arguments, trailingClosure: call.trailingClosure != nil)
                    : call.arguments.count == 1 && call.arguments.first?.label == nil && call.trailingClosure == nil
                        ? call.arguments.first?.expression : nil
                guard call.additionalTrailingClosures.isEmpty, let expression = written,
                      let condition = decodeTypedFacadeValue(expression, scope: block.scope) else { return fail(block) }
                block.parsed.append(reference.primitive == .when ? .when(condition) : .assert(condition))
                continue
            }
            if let update = collectionMutation(call, scope: block.scope) {
                block.parsed.append(update)
                continue
            }
            if let callee = Self.instanceMethodName(call.calledExpression), callee.first?.isLowercase == true {
                rejectActionStatement(call, "A step cannot call '\(callee)': each action is its own step. "
                    + "Write the shared statements in this step, or move a shared value into a helper function.")
            } else {
                rejectUnknownStatement(call)
                rejectCollectionCall(call, scope: block.scope)
            }
            return fail(block)
        }
    }

    private func parseArithmeticAssignment(_ expression: ExprSyntax, scope: TypedFacadeScope) -> AlgorithmStatementModel? {
        let lhs: ExprSyntax
        let rhs: [ExprSyntax]
        let operation: String
        if let infix = expression.as(InfixOperatorExprSyntax.self),
           let op = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator.text {
            lhs = infix.leftOperand
            rhs = [infix.rightOperand]
            operation = op
        } else if let sequence = expression.as(SequenceExprSyntax.self),
                  sequence.elements.count >= 3, let first = sequence.elements.first,
                  let op = sequence.elements.dropFirst().first?.as(BinaryOperatorExprSyntax.self)?.operator.text {
            lhs = first
            rhs = Array(sequence.elements.dropFirst(2))
            operation = op
        } else {
            return nil
        }
        guard operation == "+=" || operation == "-=", let target = algorithmTarget(lhs, scope: scope),
              let amount = decodeTypedInfix(rhs, scope: scope) else { return nil }
        if operation == "-=" { return .set(target: target, value: .subtract(target.expression, amount)) }
        if case .array = typedFacadeValueType(lhs, scope: scope) {
            return .set(target: target, value: .tupleConcatenate(target.expression, amount))
        }
        return .set(target: target, value: .add(target.expression, amount))
    }

    /// Decodes assignments to a state property, keyed element, or record field.
    private func parsePlainAssignment(_ expression: ExprSyntax, scope: TypedFacadeScope) -> AlgorithmStatementModel? {
        guard let (lhs, rhs) = Gate.splitAssignment(expression) else { return nil }
        return parseCopyAssignment(lhs, rhs, scope: scope)
            ?? parseValueAssignment(lhs, rhs, scope: scope)
    }

    /// A state field assigned another state field.
    private func parseCopyAssignment(
        _ targetSyntax: ExprSyntax, _ readSyntax: ExprSyntax, scope: TypedFacadeScope
    ) -> AlgorithmStatementModel? {
        guard copyReference(targetSyntax, in: scope) != nil, copyReference(readSyntax, in: scope) != nil,
              case .variable(let target)? = decodeTypedFacadeValue(targetSyntax, scope: scope),
              case .variable(let read)? = decodeTypedFacadeValue(readSyntax, scope: scope) else { return nil }
        return .set(target: .root(target), value: .variable(read))
    }

    private func parseValueAssignment(
        _ targetSyntax: ExprSyntax, _ valueSyntax: ExprSyntax, scope: TypedFacadeScope
    ) -> AlgorithmStatementModel? {
        guard let target = algorithmTarget(targetSyntax, scope: scope),
              let value = decodeTypedFacadeValue(valueSyntax, scope: scope,
                expectedType: typedFacadeValueType(targetSyntax, scope: scope))
        else { return nil }
        return .set(target: target, value: value)
    }

    /// For `let x = #oneOf(s)`, evaluate the rest of the block once for every member of `s`.
    private func parseChoiceLet(
        _ declaration: VariableDeclSyntax, scope: TypedFacadeScope, primitives: ModelPrimitiveBindings
    ) throws(SourceParseDiagnostic) -> (name: String, source: StateExpr, shape: CompiledValueType?)? {
        guard declaration.bindings.count == 1, let binding = declaration.bindings.first,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
              let initial = binding.initializer?.value,
              let argument = try parseChoiceArgument(initial, scope: scope, primitives: primitives)
        else { return nil }
        if decodesHelperBody {
            guard let choice = choiceDomain(argument, scope: scope) else { return nil }
            return (name, choice.domain, choice.element)
        }
        guard let source = algorithmWithSource(argument, scope: scope) else { return nil }
        return (name, source, typedFacadeValueType(argument, scope: scope)?.selectedElement)
    }

    private func parseChoiceArgument(
        _ expression: ExprSyntax, scope: TypedFacadeScope, primitives: ModelPrimitiveBindings
    ) throws(SourceParseDiagnostic) -> ExprSyntax? {
        try primitives.oneOfArgument(in: expression) { scope.containsBinding(named: $0) }
    }

    /// The members `#oneOf(s)` chooses among must have a resolved element type.
    func choiceDomain(_ syntax: ExprSyntax, scope: TypedFacadeScope,
                      element: CompiledValueType? = nil) -> (domain: StateExpr, element: CompiledValueType)? {
        // A leading nil (or a domain containing nil only) needs the declared
        // parameter type. Check each present element before adopting that type.
        if let element, let wrapped = element.optionalScalar, let array = syntax.as(ArrayExprSyntax.self) {
            for item in array.elements where !item.expression.is(NilLiteralExprSyntax.self) {
                guard let actual = typedFacadeValueType(item.expression, scope: scope),
                      actual == wrapped || actual == element else { return nil }
            }
            guard let domain = decodeSetLiteral(array, elementType: element, scope: scope) else { return nil }
            return (domain, element)
        }
        guard let members = collectionMembers(syntax, scope: scope), members.element.resolved else { return nil }
        return members
    }

    /// Build a set of members from a Swift collection. A generic helper knows
    /// its collection structure before its element type is specialized.
    func collectionMembers(_ syntax: ExprSyntax, scope: TypedFacadeScope) -> (domain: StateExpr, element: CompiledValueType)? {
        guard let value = decodeTypedFacadeValue(syntax, scope: scope) else { return nil }
        if case .integerRange = value { return (value, .int) }
        switch typedFacadeValueType(syntax, scope: scope) {
        case .set(let element)?:
            return (value, element)
        case .array(let element)?:
            let index = structuralBinderName(.expression, of: syntax)
            return (.setMap(.tupleDynamicAccess(value, .variable(index)), index, .domain(value)), element)
        default:
            return nil
        }
    }

    /// The action or function a call statement names: `name(...)` or `self.name(...)`.
    private static func instanceMethodName(_ callee: ExprSyntax) -> String? {
        let name: String
        if let reference = callee.as(DeclReferenceExprSyntax.self) {
            name = reference.baseName.sourceIdentifierName
        } else if let member = callee.as(MemberAccessExprSyntax.self),
                  member.base?.as(DeclReferenceExprSyntax.self)?.baseName.tokenKind == .keyword(.self) {
            name = member.declName.baseName.sourceIdentifierName
        } else {
            return nil
        }
        return name
    }

    private func planStructHelperCall(
        _ call: FunctionCallExprSyntax, named name: String, methods: [FunctionDeclSyntax],
        caller: TypedFacadeScope, model: TypedFacadeScope
    ) -> AlgorithmParseBlock? {
        guard methods.count == 1, let method = methods.first, let body = method.body,
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              method.signature.returnClause == nil, method.signature.effectSpecifiers == nil,
              method.genericParameterClause == nil, method.genericWhereClause == nil, method.attributes.isEmpty,
              !method.modifiers.contains(where: { ["static", "class"].contains($0.name.text) }) else {
            rejectActionStatement(call, "Use a single non-generic mutating helper method with no result, throws, async or trailing closures.")
            return nil
        }
        let parameters = method.signature.parameterClause.parameters
        guard call.arguments.count == parameters.count else {
            rejectActionStatement(call, "The mutating helper '\(name)' takes \(parameters.count) arguments.")
            return nil
        }
        var scope = model
        var names: Set<String> = []
        var bindings: [(name: String, value: StateExpr)] = []
        for (parameter, argument) in zip(parameters, call.arguments) {
            let label = parameter.firstName.sourceIdentifierName
            let local = (parameter.secondName ?? parameter.firstName).sourceIdentifierName
            guard parameter.attributes.isEmpty, parameter.ellipsis == nil, parameter.defaultValue == nil,
                  !parameter.type.is(AttributedTypeSyntax.self), local != "_", names.insert(local).inserted,
                  argument.label?.sourceIdentifierName == (label == "_" ? nil : label),
                  let type = try? sourceTypeResolver.resolve(parameter.type), type.resolved,
                  let supplied = typedFacadeValueType(argument.expression, scope: caller), supplied == type,
                  let value = decodeTypedFacadeValue(argument.expression, scope: caller, expectedType: type) else {
                rejectActionStatement(argument, "Use the declared label and type for the value parameter '\(local)'. "
                    + "Mutating helper arguments cannot be variadic, defaulted, or inout.")
                return nil
            }
            let binder = structuralBinderName(.statement, of: parameter)
            bindings.append((binder, value))
            scope = scope.extending(
                binding: local, to: .variable(binder), shape: type,
                dependsOnChoice: caller.dependsOnChoice(value))
        }
        // Arguments read the caller's working state in source order. The helper sees only the model and its own bindings.
        return AlgorithmParseBlock(body.statements, scope: scope, helperName: name) { statements in
            .inlineStatements(bindings.reversed().reduce(statements) { body, binding in
                [.letBinding(variable: .local(binding.name), value: binding.value, body)]
            })
        }
    }

    private func rejectActionStatement(_ source: some SyntaxProtocol, _ message: String) {
        guard algorithmSourceDiagnostic == nil else { return }
        algorithmSourceDiagnostic = .init(message: message, source: source)
    }

    /// Decodes a lexical value. Algorithm declarations use it as an alias;
    /// step statements bind its value at that position in the transition.
    func parseFormalLet(
        _ declaration: VariableDeclSyntax,
        scope: TypedFacadeScope
    ) -> (name: String, value: StateExpr, shape: CompiledValueType?)? {
        guard declaration.bindingSpecifier.text == "let",
              declaration.bindings.count == 1,
              let binding = declaration.bindings.first,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
              let initializer = binding.initializer?.value else { return nil }
        let arrayType = localArrayType(binding)
        guard let value = decodeTypedFacadeValue(initializer, scope: scope, expectedType: arrayType,
                requiresFormalResult: requiresFormalIntegerResult(binding.typeAnnotation))
        else { return nil }
        return (name, localArrayValue(value, type: arrayType, binding: binding),
            arrayType ?? typedFacadeValueType(initializer, scope: scope))
    }

    private func copyReference(_ expression: ExprSyntax, in scope: TypedFacadeScope) -> TokenSyntax? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) { return reference.baseName }
        if authoredField(expression, scope: scope) != nil {
            return expression.as(MemberAccessExprSyntax.self)?.declName.baseName
        }
        return nil
    }

    private func collectionMutation(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> AlgorithmStatementModel? {
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.declName.argumentNames == nil,
              let receiver = member.base, call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              let target = algorithmTarget(receiver, scope: scope) else { return nil }
        let method = member.declName.baseName.sourceIdentifierName
        let type = typedFacadeValueType(receiver, scope: scope)
        if method == "swapAt" {
            guard case .array(let element) = type, call.arguments.count == 2, call.arguments.allSatisfy({ $0.label == nil }),
                  let first = call.arguments.first.flatMap({
                      typedSelection(of: target.expression, type: .array(element), at: $0.expression, scope: scope)
                  }),
                  let second = call.arguments.last.flatMap({
                      typedSelection(of: target.expression, type: .array(element), at: $0.expression, scope: scope)
                  }) else { return nil }
            return .set(target: target, value: .tupleSwapping(target.expression, first.selector, second.selector))
        }
        if method == "updateValue" || method == "removeValue" {
            let update = method == "updateValue" ? "updatingValue" : "removingValue"
            guard let value = decodeDictionaryKeyChange(update, base: target.expression, arguments: call.arguments,
                type: type, scope: scope) else { return nil }
            return .set(target: target, value: value)
        }
        if method == "removeFirst" || method == "removeLast" {
            guard case .array = type, call.arguments.isEmpty else { return nil }
            let index = method == "removeFirst" ? StateExpr.int(1) : .tupleLength(target.expression)
            return .set(target: target, value: .tupleRemoving(target.expression, index))
        }
        if method == "insert", call.arguments.count == 2 {
            guard case .array(let element) = type, let inserted = call.arguments.first, inserted.label == nil,
                  let place = call.arguments.last, place.label?.text == "at",
                  let value = decodeTypedFacadeValue(inserted.expression, scope: scope, expectedType: element),
                  let index = typedSelection(of: target.expression, type: type, at: place.expression, scope: scope)
            else { return nil }
            return .set(target: target, value: .tupleInserting(target.expression, index.selector, value))
        }
        guard call.arguments.count == 1, let argument = call.arguments.first else { return nil }
        if let label = argument.label {
            guard case .array(let element) = type else { return nil }
            switch (method, label.text) {
            case ("remove", "at"):
                guard let index = typedSelection(of: target.expression, type: .array(element),
                    at: argument.expression, scope: scope) else { return nil }
                return .set(target: target, value: .tupleRemoving(target.expression, index.selector))
            case ("append", "contentsOf"):
                guard case .array = typedFacadeValueType(argument.expression, scope: scope),
                      let batch = decodeTypedFacadeValue(argument.expression, scope: scope, expectedType: .array(element))
                else { return nil }
                return .set(target: target, value: .tupleConcatenate(target.expression, batch))
            default: return nil
            }
        }
        let updates = ["append": "appending", "insert": "inserting", "remove": "removing", "formUnion": "union",
                       "formIntersection": "intersection", "subtract": "subtracting"]
        if ["formUnion", "formIntersection", "subtract"].contains(method), case .set = type,
           !isSetOperand(argument.expression, scope: scope) {
            rejectActionStatement(argument, "`\(method)` takes a set here. Write "
                + "`Set(\(argument.expression.trimmedDescription))`.")
            return nil
        }
        guard let update = updates[method],
              let value = decodeCollectionUpdate(update, base: target.expression, operand: argument.expression,
                type: type, scope: scope) else { return nil }
        return .set(target: target, value: value)
    }

    /// Swift's set changes take any sequence. The models take a set, or an array literal read as one.
    private func isSetOperand(_ operand: ExprSyntax, scope: TypedFacadeScope) -> Bool {
        let operand = unparenthesized(operand)
        if operand.is(ArrayExprSyntax.self) { return true }
        if case .array = typedFacadeValueType(operand, scope: scope) { return false }
        // Swift Syntax leaves `a...b` as a flat sequence until its operators are folded.
        let operators = operand.as(SequenceExprSyntax.self).map { Array($0.elements) }
            ?? operand.as(InfixOperatorExprSyntax.self).map { [$0.operator] } ?? []
        return !operators.contains { ["..<", "..."].contains($0.as(BinaryOperatorExprSyntax.self)?.operator.text) }
    }

    /// Names the changes an action can make when a call on a stored array or set is not one of them.
    private func rejectCollectionCall(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) {
        guard algorithmParseFailure == nil, let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              let receiver = member.base else { return }
        let labels = call.arguments.map { $0.label?.text }
        let change = (member.declName.baseName.sourceIdentifierName, labels)
        let kind: String, supported: [(String, [String?])], names: String
        switch typedFacadeValueType(receiver, scope: scope) {
        case .array:
            kind = "an array"
            supported = [("append", [nil]), ("append", ["contentsOf"]), ("insert", [nil, "at"]), ("remove", ["at"]),
                         ("removeFirst", []), ("removeLast", []), ("swapAt", [nil, nil])]
            names = "`append(_:)`, `append(contentsOf:)`, `insert(_:at:)`, `remove(at:)`, `removeFirst()`, `removeLast()` "
                + "and `swapAt(_:_:)`"
        case .set:
            kind = "a set"
            supported = ["insert", "remove", "formUnion", "formIntersection", "subtract"].map { ($0, [nil]) }
            names = "`insert(_:)`, `remove(_:)`, `formUnion(_:)`, `formIntersection(_:)` and `subtract(_:)`"
        default: return
        }
        guard !supported.contains(where: { $0 == change }) else { return }
        rejectActionStatement(call, "An action cannot make the call '\(call.trimmedDescription)'. It changes \(kind) with "
            + "\(names). For any other change, assign the new value.")
    }

    /// `let next = queue.removeFirst()` both reads and changes the array, which a `let` in a step cannot do.
    private func rejectRemovedValue(_ declaration: VariableDeclSyntax, scope: TypedFacadeScope) {
        guard algorithmParseFailure == nil, let value = declaration.bindings.first?.initializer?.value,
              let call = unparenthesized(value).as(FunctionCallExprSyntax.self),
              let member = call.calledExpression.as(MemberAccessExprSyntax.self), let receiver = member.base,
              ["removeFirst", "removeLast", "remove"].contains(member.declName.baseName.sourceIdentifierName),
              case .array = typedFacadeValueType(receiver, scope: scope) else { return }
        rejectActionStatement(call, "A `let` cannot take a value out of an array. Read the element first, such as "
            + "`\(receiver.trimmedDescription)[0]`, then remove it in its own statement.")
    }

    struct SwiftIfConditions {
        let predicate: StateExpr
        let choices: [(variable: String, source: StateExpr)]
        let observesChoice: Bool

        func branch(_ body: [AlgorithmStatementModel], otherwise fallback: [AlgorithmStatementModel]) -> AlgorithmStatementModel {
            choices.reversed().reduce(.ifElse(predicate, body, fallback)) { branch, choice in
                .with(variable: choice.variable, source: choice.source, [branch])
            }
        }
    }

    func parseSwiftIfConditions(
        _ elements: ConditionElementListSyntax, scope: TypedFacadeScope, primitives: ModelPrimitiveBindings
    ) -> SwiftIfConditions? {
        var prefix: StateExpr?
        var choices: [(variable: String, source: StateExpr)] = []
        var observesChoice = false
        for element in elements {
            guard case .expression(let syntax) = element.condition else {
                rejectActionStatement(element, "An `if` in a step tests Boolean conditions; it binds no value.")
                return nil
            }
            do {
                if let argument = try parseChoiceArgument(syntax, scope: scope, primitives: primitives) {
                    guard let choice = choiceDomain(argument, scope: scope), choice.element == .bool else {
                        rejectActionStatement(syntax, "An `if` condition must choose from a collection of Boolean values.")
                        return nil
                    }
                    // A false prefix reaches the else arm once. A reached empty domain has no successor.
                    let source = prefix.map { StateExpr.ifThenElse($0, choice.domain, .setLiteral([.bool(false)])) }
                        ?? choice.domain
                    let variable = structuralBinderName(.expression, of: syntax)
                    choices.append((variable, source))
                    prefix = .variable(variable)
                    observesChoice = true
                    continue
                }
            } catch {
                algorithmSourceDiagnostic = error
                return nil
            }
            guard let predicate = decodeTypedFacadeValue(syntax, scope: scope) else {
                rejectActionStatement(element, "An `if` in a step tests Boolean conditions; it binds no value.")
                return nil
            }
            prefix = prefix.map { .and($0, predicate) } ?? predicate
            observesChoice = observesChoice || scope.dependsOnChoice(predicate)
        }
        guard let prefix else { return nil }
        return .init(predicate: prefix, choices: choices, observesChoice: observesChoice)
    }

    /// Record the choice arm reached, including a branch ending in an early step result.
    func markingChoice(_ statements: [AlgorithmStatementModel], at site: TokenSyntax,
                       through end: some SyntaxProtocol) -> [AlgorithmStatementModel] {
        guard let offset = locateArm(site, from: site, through: end) else { return statements }
        return [.when(.bool(true), armOffset: offset)] + statements
    }

    /// Keep a later arm's choices inside the preceding arm's fallback.
    private func planIfStatement(
        _ statement: IfExprSyntax, scope: TypedFacadeScope, primitives: ModelPrimitiveBindings
    ) -> AlgorithmStatementParse? {
        var arms: [(SwiftIfConditions, [AlgorithmStatementModel])] = []

        func complete(otherwise fallback: [AlgorithmStatementModel]) -> AlgorithmStatementParse {
            let nested = arms.reversed().reduce(fallback) { tail, arm in
                [arm.0.branch(arm.1, otherwise: tail)]
            }
            return .inlineStatements(nested)
        }

        func nextArm(_ arm: IfExprSyntax, followsChoice: Bool = false) -> AlgorithmStatementParse? {
            guard let conditions = parseSwiftIfConditions(arm.conditions, scope: scope, primitives: primitives)
            else { return nil }
            let observesChoice = followsChoice || conditions.observesChoice
            return .body(arm.body.statements, scope) { statements in
                let selected = observesChoice ? self.markingChoice(statements, at: arm.ifKeyword, through: arm.conditions) : statements
                arms.append((conditions, selected))
                switch arm.elseBody {
                case .ifExpr(let next)?: return nextArm(next, followsChoice: observesChoice)
                case .codeBlock(let fallback)?:
                    return .body(fallback.statements, scope) { statements in
                        let branch = observesChoice
                            ? arm.elseKeyword.map { self.markingChoice(statements, at: $0, through: $0) } ?? statements
                            : statements
                        return complete(otherwise: branch)
                    }
                case nil: return complete(otherwise: [])
                }
            }
        }
        return nextArm(statement)
    }

    /// `switch v { case .a, .b: ... default: ... }`: a conditional with one arm for each case. Over an enum whose
    /// cases carry payloads, an arm tests the tag and binds each payload value its pattern names.
    private func planSwitchStatement(_ choice: SwitchExprSyntax, scope: TypedFacadeScope) -> AlgorithmStatementParse? {
        struct Arm {
            let condition: StateExpr
            let scope: TypedFacadeScope
            let bindings: [(name: String, value: StateExpr)]
            let statements: CodeBlockItemListSyntax
        }
        func failure(_ source: some SyntaxProtocol, _ reason: String) -> AlgorithmStatementParse? {
            rejectActionStatement(source, reason)
            return nil
        }
        // A case whose only statement is `break` does nothing.
        func body(_ statements: CodeBlockItemListSyntax) -> CodeBlockItemListSyntax {
            guard statements.count == 1, case .stmt(let only)? = statements.first?.item,
                  only.is(BreakStmtSyntax.self) else { return statements }
            return []
        }
        guard let subject = decodeTypedFacadeValue(choice.subject, scope: scope) else { return nil }
        let subjectType = typedFacadeValueType(choice.subject, scope: scope)
        var variant: CompiledVariantType?
        if case .named(let name)? = subjectType { variant = sourceTypeResolver.enums.variants[name] }
        var arms: [Arm] = []
        var fallback: CodeBlockItemListSyntax?
        for item in choice.cases {
            guard let branch = item.as(SwitchCaseSyntax.self) else {
                return failure(item, "A `switch` in a step has no `#if` among its cases.")
            }
            if branch.label.is(SwitchDefaultLabelSyntax.self) {
                fallback = body(branch.statements)
                continue
            }
            guard let label = branch.label.as(SwitchCaseLabelSyntax.self),
                  label.caseItems.allSatisfy({ $0.whereClause == nil }) else {
                return failure(branch.label, "A case of a `switch` in a step names values, with no `where`.")
            }
            if let variant {
                guard label.caseItems.count == 1, let caseItem = label.caseItems.first,
                      let pattern = variantPattern(caseItem.pattern),
                      let declared = variant.variantCase(named: pattern.caseName),
                      pattern.payload.count == declared.payload.count || pattern.bare,
                      !pattern.payload.contains(where: { if case .compared = $0 { true } else { false } }) else {
                    return failure(label, "Each case of a `switch` over \(variant.name) names one of its cases, "
                        + "as in `case .node(let left, _, let right):`, binding each payload value or `_`.")
                }
                // The generated machine reads a payload only through Swift's own `switch`, so the test is a switch
                // to a Boolean, and each payload value is the one element of a switch to a set.
                func armSwitch(_ body: (CompiledVariantCase) -> (bindings: [String?], value: StateExpr)) -> StateExpr {
                    .variantSwitch(subject, variant.cases.map { other in
                        let arm = body(other)
                        return .init(variant: variant, declaration: other, bindings: arm.bindings, body: arm.value)
                    })
                }
                let unbound = { (other: CompiledVariantCase) in [String?](repeating: nil, count: other.payload.count) }
                let condition = armSwitch { (unbound($0), .bool($0.name == declared.name)) }
                var armScope = scope
                var bindings: [(name: String, value: StateExpr)] = []
                for (index, name) in pattern.bindings(declared).enumerated() {
                    guard let name else { continue }
                    let binder = structuralBinderName(.statement, of: caseItem, ordinal: 2 * index)
                    let payload = structuralBinderName(.statement, of: caseItem, ordinal: 2 * index + 1)
                    bindings.append((binder, armSwitch { other in
                        guard other.name == declared.name else { return (unbound(other), .setLiteral([])) }
                        var named = unbound(other)
                        named[index] = payload
                        return (named, .setLiteral([.variable(payload)]))
                    }))
                    armScope = armScope.extending(binding: name, to: .variable(binder), shape: declared.payload[index])
                }
                arms.append(.init(condition: condition, scope: armScope, bindings: bindings,
                    statements: body(branch.statements)))
                continue
            }
            var condition: StateExpr?
            for caseItem in label.caseItems {
                guard let syntax = caseItem.pattern.as(ExpressionPatternSyntax.self)?.expression,
                      let value = decodeTypedFacadeValue(syntax, scope: scope, expectedType: subjectType) else {
                    return failure(caseItem, "A case of a `switch` in a step names values of the subject's type.")
                }
                let test = StateExpr.equal(subject, value)
                condition = condition.map { .or($0, test) } ?? test
            }
            guard let condition else { return nil }
            arms.append(.init(condition: condition, scope: scope, bindings: [], statements: body(branch.statements)))
        }
        guard !arms.isEmpty else { return failure(choice, "A `switch` in a step names at least one case.") }
        var parsed: [(StateExpr, [AlgorithmStatementModel])] = []

        func nextArm(_ index: Int) -> AlgorithmStatementParse? {
            guard index < arms.count else {
                guard let fallback else { return .complete(.conditional(parsed, otherwise: [])) }
                return .body(fallback, scope) { .complete(.conditional(parsed, otherwise: $0)) }
            }
            let arm = arms[index]
            return .body(arm.statements, arm.scope) { statements in
                var bound = statements
                for binding in arm.bindings.reversed() {
                    bound = [.with(variable: binding.name, source: binding.value, bound)]
                }
                parsed.append((arm.condition, bound))
                return nextArm(index + 1)
            }
        }
        return nextArm(0)
    }

    private func algorithmWithSource(
        _ syntax: ExprSyntax,
        scope: TypedFacadeScope
    ) -> StateExpr? {
        finiteAlgorithmDomain(syntax).map { domain in
            StateExpr.setLiteral(domain.values.map(StateExpr.value))
        } ?? decodeTypedFacadeValue(syntax, scope: scope)
    }

    private func algorithmTarget(
        _ expression: ExprSyntax?,
        scope: TypedFacadeScope
    ) -> AlgorithmLValueModel? {
        guard let expression else { return nil }
        if let field = authoredField(expression, scope: scope) { return .root(field.0) }
        // Plain Swift `dict[key]!.field = v` and `dict[k]![k2]! = v` write through the unwrapped entry.
        if decodesHelperBody, let unwrap = expression.as(ForceUnwrapExprSyntax.self),
           unwrap.expression.is(SubscriptCallExprSyntax.self) {
            let target = algorithmTarget(unwrap.expression, scope: scope)
            if case .dictionaryEntry(let base, let key) = target { return .function(base: base, key: key) }
            return target
        }
        if let subscriptCall = expression.as(SubscriptCallExprSyntax.self),
           case .dictionary = typedFacadeValueType(subscriptCall.calledExpression, scope: scope),
           let base = algorithmTarget(subscriptCall.calledExpression, scope: scope),
           case .functionApply(_, let key) = decodeTypedFacadeValue(expression, scope: scope) {
            if decodesHelperBody {
                switch declaredSwiftType(subscriptCall.calledExpression, scope: scope) {
                case .swiftDictionary?, .formalDictionary?: return .dictionaryEntry(base: base, key: key)
                default: break
                }
            }
            return .function(base: base, key: key)
        }
        if let subscriptCall = expression.as(SubscriptCallExprSyntax.self),
           case .array = typedFacadeValueType(subscriptCall.calledExpression, scope: scope),
           let base = algorithmTarget(subscriptCall.calledExpression, scope: scope),
           case .tupleDynamicAccess(_, let index) = decodeTypedFacadeValue(expression, scope: scope) {
            return .element(base: base, index: index)
        }
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            if let bound = scope.value(for: reference) {
                guard case .variable(let root) = bound else { return nil }
                return .root(root)
            }
            return .root(reference.baseName.sourceIdentifierName)
        }
        if let access = expression.as(MemberAccessExprSyntax.self),
           let base = access.base,
           let type = typedFacadeValueType(base, scope: scope),
           let target = algorithmTarget(base, scope: scope), let fields = type.recordFields {
            let member = access.declName.baseName
            let name = member.sourceIdentifierName
            guard let field = fields.first(where: { $0.name == name }) else {
                rejectActionStatement(member, "Value of type '\(type.swiftType)' has no member '\(name)'.")
                return nil
            }
            return .field(target, field.name)
        }
        return nil
    }

    func finiteAlgorithmDomain(_ expression: ExprSyntax) -> (typeName: String, values: [TLAValue])? {
        guard let access = expression.as(MemberAccessExprSyntax.self),
              access.declName.baseName.sourceIdentifierName == "all",
              let type = access.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName,
              let values = enumDefinition(named: type)?.finiteValues, !values.isEmpty
        else { return nil }
        return (type, values)
    }

}
