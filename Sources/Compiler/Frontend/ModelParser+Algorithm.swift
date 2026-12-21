import SwiftTLA
import SwiftTLACompilerSupport
import SwiftSyntax

private enum AlgorithmSourceConstruct: Equatable {
    case formalDefinition
    case macro
    case scopedLocal(scope: String)
    case procedure
    case each
    case fixedProcess
    case doStep
    case whileStep
    case loopStep
    case invariant
    case reachable
    case leadsTo
    case eventually
    case always
    case alwaysEventually
    case eventuallyAlways
    case fairness
    case assume
    case stateConstraint
    case actionConstraint
    case choiceArm
    case whenCondition
    case assert
    case assign
    case call
    case `return`
    case stop
    case skip
    case ifElse
    case either
    case choose
    case with
    case letBinding

    var invalidPlacement: InvalidAlgorithmComponent? {
        switch self {
        case .fairness: .genericFairness
        case .assume: .assumption
        default: nil
        }
    }

    // A collection update assigns the corresponding expression to the same location.
    static let collectionUpdateExpressions = [
        "append": "appending", "insert": "inserting", "remove": "removing", "formUnion": "union",
        "updateValue": "updatingValue", "removeValue": "removingValue"
    ]

    init?(_ expression: ExprSyntax) {
        if let reference = Self.reference(in: expression) {
            self.init(reference)
            return
        }
        guard let member = expression.as(MemberAccessExprSyntax.self) else { return nil }
        let name = member.declName.baseName.sourceIdentifierName
        if name == "ElseIf", member.base?.is(FunctionCallExprSyntax.self) == true {
            self = .ifElse
            return
        }
        if member.declName.argumentNames == nil, member.base != nil,
           name == "set" || name == "swapAt" || Self.collectionUpdateExpressions[name] != nil {
            self = .assign
            return
        }
        guard let scope = member.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName else { return nil }
        switch member.declName.baseName.sourceIdentifierName {
        case "localVar": self = .scopedLocal(scope: scope)
        default: return nil
        }
    }

    static func referenceName(in expression: ExprSyntax) -> String? {
        reference(in: expression)?.baseName.sourceIdentifierName
    }

    private init?(_ reference: DeclReferenceExprSyntax) {
        switch reference.baseName.sourceIdentifierName {
        case "FormalDefinition": self = .formalDefinition
        case "Macro": self = .macro
        case "Procedure": self = .procedure
        case "Each": self = .each
        case "Process": self = .fixedProcess
        case "Do": self = .doStep
        case "While": self = .whileStep
        case "Loop": self = .loopStep
        case "Invariant": self = .invariant
        case "Reachable": self = .reachable
        case "LeadsTo": self = .leadsTo
        case "Eventually": self = .eventually
        case "Always": self = .always
        case "AlwaysEventually": self = .alwaysEventually
        case "EventuallyAlways": self = .eventuallyAlways
        case "WeakFairness", "StrongFairness", "WeakFairnessNext", "StrongFairnessNext":
            self = .fairness
        case "Assume": self = .assume
        case "StateConstraint": self = .stateConstraint
        case "ActionConstraint": self = .actionConstraint
        case "When": self = .choiceArm
        case "Guard": self = .whenCondition
        case "Assert": self = .assert
        case "Assign": self = .assign
        case "Call": self = .call
        case "Return": self = .return
        case "Stop": self = .stop
        case "Skip": self = .skip
        case "If": self = .ifElse
        case "Either": self = .either
        case "Choose": self = .choose
        case "With": self = .with
        case "Let": self = .letBinding
        default: return nil
        }
    }

    private static func reference(in expression: ExprSyntax) -> DeclReferenceExprSyntax? {
        expression.as(DeclReferenceExprSyntax.self)
            ?? expression.as(GenericSpecializationExprSyntax.self)?
                .expression.as(DeclReferenceExprSyntax.self)
    }
}

extension ParserSession {
    private func unsupportedAlgorithmSourceDiagnostic<Node: SyntaxProtocol>(
        named sourceName: String,
        source: Node
    ) -> SourceParseDiagnostic {
        let sourceText = source.description.trimmingCharacters(in: .whitespacesAndNewlines)
        let structModel = authoredState.namesFieldsBare
        let construct = structModel ? "model statement" : "Algorithm declaration"
        return .init(
            code: .unsupportedLanguageConstruct,
            message: "\(structModel ? "Model statement" : "Algorithm declaration") '\(sourceName)' is not supported.",
            source: sourceText,
            sourcePath: [structModel ? "turn" : "Algorithm", sourceName],
            sourceSpan: .init(
                location: .utf8Offset(source.positionAfterSkippingLeadingTrivia.utf8Offset),
                utf8Length: sourceText.utf8.count
            ),
            expected: "a supported \(construct)",
            actual: "unknown \(construct) '\(sourceName)'",
            nextSafeAction: structModel
                ? "Write the turn using supported Swift statements or move shared calculations into a pure helper method."
                : "Use a declaration supported by Algorithm."
        )
    }

    private func unsupportedAlgorithmSourceDiagnostic<Node: SyntaxProtocol>(
        in expression: ExprSyntax,
        source: Node
    ) -> SourceParseDiagnostic? {
        guard let sourceName = AlgorithmSourceConstruct.referenceName(in: expression) else { return nil }
        return unsupportedAlgorithmSourceDiagnostic(named: sourceName, source: source)
    }

    private func recordAlgorithmSourceDiagnostic<Node: SyntaxProtocol>(
        named sourceName: String,
        source: Node
    ) {
        if algorithmSourceDiagnostic == nil {
            algorithmSourceDiagnostic = unsupportedAlgorithmSourceDiagnostic(
                named: sourceName,
                source: source
            )
        }
    }

    private func recordInvalidAlgorithmPlacement<Node: SyntaxProtocol>(
        _ component: InvalidAlgorithmComponent,
        named sourceName: String,
        source: Node
    ) {
        guard algorithmSourceDiagnostic == nil else { return }
        let sourceText = source.description.trimmingCharacters(in: .whitespacesAndNewlines)
        let structModel = authoredState.namesFieldsBare
        let attribute = component == .assumption ? "@Assumption" : "@Fairness"
        algorithmSourceDiagnostic = .init(
            code: .invalidLanguagePlacement,
            message: structModel ? "'\(sourceName)' is not a statement in a model turn."
                : "Algorithm declaration '\(sourceName)' is not valid in this position.",
            source: sourceText,
            sourcePath: [structModel ? "turn" : "Algorithm", sourceName],
            sourceSpan: .init(
                location: .utf8Offset(source.positionAfterSkippingLeadingTrivia.utf8Offset),
                utf8Length: sourceText.utf8.count
            ),
            expected: structModel ? "a \(attribute) declaration on the model struct" : component.expectedPlacement,
            actual: structModel ? "a call inside a model turn" : component.actualPlacement,
            nextSafeAction: structModel
                ? "Declare the rule on the model struct using \(attribute)."
                : component.nextSafeAction
        )
    }

    static func procedureParameterInitialValue(_ type: String) -> StateExpr {
        switch type {
        case "Int": .value(.int(0))
        case "Bool": .value(.bool(false))
        case "String": .value(.string(""))
        default: .value(.constant("default_\(type)"))
        }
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
        for argument in call.arguments {
            guard let label = argument.label else { return nil }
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
                guard let expression = decodeAlgorithmStateExpression(argument.expression, scope: scope),
                      let resolved = typedFacadeValueType(argument.expression, scope: scope) else { return nil }
                value = expression
                type = resolved
            }
            fields.append(.init(name: label.sourceIdentifierName, value: value))
            types.append(.init(name: label.sourceIdentifierName, type: type))
        }
        let payload = types.isEmpty ? CompiledValueType.tuple([]) : .record(types.sorted { $0.name < $1.name })
        let message = CompiledValueType.record([.init(name: name, type: payload)])
        if !outputCases.contains(message) { outputCases.append(message) }
        return TransitionEffectCall(name, fields: fields)
    }

    func effectObservation(_ expression: ExprSyntax, scope: TypedFacadeScope) -> StateExpr? {
        guard effectBinding != nil, let member = expression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "wasOnlyRequest",
              let call = member.base?.as(FunctionCallExprSyntax.self) else { return nil }
        return parseEffectCall(call, scope: scope)?.wasOnlyRequest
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
        var iterator: CodeBlockItemListSyntax.Iterator
        var isAtEnd: Bool {
            var remaining = iterator
            return remaining.next() == nil
        }
        var scope: TypedFacadeScope
        var parsed: [AlgorithmStatementModel] = []
        /// A `let` binds the rest of its block: to one value, or to each element of a `#oneOf` source.
        var bindings: [(prefix: [AlgorithmStatementModel], name: String, value: StateExpr, chooses: Bool)] = []
        var position = 0
        var statement: CodeBlockItemSyntax?
        let finish: (([AlgorithmStatementModel]) -> AlgorithmStatementParse?)?
        let helperName: String?

        init(_ statements: CodeBlockItemListSyntax, scope: TypedFacadeScope,
             helperName: String? = nil,
             finish: (([AlgorithmStatementModel]) -> AlgorithmStatementParse?)? = nil) {
            iterator = statements.makeIterator()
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
        _ statements: CodeBlockItemListSyntax,
        scope: TypedFacadeScope,
        helpers: StructActionHelpers? = nil,
        processReturn: ((ExprSyntax, TypedFacadeScope) -> [AlgorithmStatementModel]?)? = nil
    ) -> [AlgorithmStatementModel]? {
        var block = AlgorithmParseBlock(statements, scope: scope)
        var parents: [AlgorithmParseBlock] = []
        var next: AlgorithmStatementParse?

        func fail(_ block: AlgorithmParseBlock) -> [AlgorithmStatementModel]? {
            if algorithmParseFailure == nil, let statement = block.statement {
                algorithmParseFailure = "Statement \(block.position) could not be decoded: "
                    + "'\(statement.description.trimmingCharacters(in: .whitespacesAndNewlines))'."
            }
            return nil
        }

        func failNestedStatement() -> [AlgorithmStatementModel]? {
            parents.last.flatMap(fail)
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
                block.completeBindings()
                guard let finish = block.finish else { return block.parsed }
                let parsed = block.parsed
                block = parents.removeLast()
                guard let resumed = finish(parsed) else { return fail(block) }
                next = resumed
                continue
            }
            block.position += 1
            block.statement = statement
            if let processReturn, let condition = statement.item.as(GuardStmtSyntax.self) {
                var remaining: [CodeBlockItemSyntax] = []
                while let item = block.iterator.next() { remaining.append(item) }
                guard block.helperName == nil, parents.allSatisfy({ $0.helperName == nil && $0.isAtEnd }),
                      let test = parseSwiftIfConditions(condition.conditions, scope: block.scope, primitives: helpers?.primitives),
                      let yes = parseAlgorithmStatements(CodeBlockItemListSyntax(remaining), scope: block.scope,
                          helpers: helpers, processReturn: processReturn),
                      let no = parseAlgorithmStatements(condition.body.statements, scope: block.scope,
                          helpers: helpers, processReturn: processReturn) else { return fail(block) }
                block.parsed.append(test.branch(yes, otherwise: no))
                continue
            }
            if let processReturn, let returned = statement.item.as(ReturnStmtSyntax.self) {
                guard block.helperName == nil, block.isAtEnd,
                      parents.allSatisfy({ $0.helperName == nil && $0.isAtEnd }),
                      let value = returned.expression,
                      let result = processReturn(value, block.scope) else {
                    rejectActionStatement(returned, "Return the step result at the end of each branch.")
                    return fail(block)
                }
                block.parsed += result
                continue
            }
            if case .decl(let declaration) = statement.item,
               let variable = declaration.as(VariableDeclSyntax.self) {
                guard variable.bindingSpecifier.text == "let" else {
                    rejectActionStatement(variable, "A step has no mutable local: declare it with `let`, "
                        + "or keep the value in a State field.")
                    return fail(block)
                }
                let saved = structuralBinderName(.statement, of: variable)
                do {
                    if let choice = try parseChoiceLet(variable, scope: block.scope, primitives: helpers?.primitives) {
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
                guard let binding = parseFormalLet(variable, scope: block.scope) else { return fail(block) }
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
                guard let parsed = planIfStatement(choice, scope: block.scope, primitives: helpers?.primitives)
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
            if let helpers, let name = Self.instanceMethodName(call.calledExpression), let methods = helpers.methods[name] {
                if call.calledExpression.is(DeclReferenceExprSyntax.self), block.scope.containsBinding(named: name) {
                    rejectActionStatement(call, "The local '\(name)' shadows this model's helper. Qualify the call with self.")
                    return fail(block)
                }
                if block.helperName == name || parents.contains(where: { $0.helperName == name }) {
                    rejectActionStatement(call, "The mutating helper '\(name)' recurses. A step helper cannot call itself directly or indirectly.")
                    return fail(block)
                }
                guard let helper = planStructHelperCall(call, named: name, methods: methods,
                    caller: block.scope, model: helpers.scope) else { return fail(block) }
                parents.append(block)
                block = helper
                continue
            }
            let construct: AlgorithmSourceConstruct
            if let helpers, let reference = ModelPrimitive.when.call(in: call.calledExpression)
                ?? ModelPrimitive.assert.call(in: call.calledExpression) {
                do {
                    try helpers.primitives.validate(reference, at: call.calledExpression,
                        lexical: block.scope.containsBinding(named: reference.lookupName))
                } catch {
                    algorithmSourceDiagnostic = error
                    return fail(block)
                }
                construct = reference.primitive == .when ? .whenCondition : .assert
            } else if let parsed = AlgorithmSourceConstruct(call.calledExpression) {
                construct = parsed
            } else {
                if let callee = Self.instanceMethodName(call.calledExpression), callee.first?.isLowercase == true {
                    rejectActionStatement(call, "A step cannot call '\(callee)': each action is its own step. "
                        + "Write the shared statements in this step, or move a shared value into a helper function.")
                    return failNestedStatement()
                }
                guard let sourceName = AlgorithmSourceConstruct.referenceName(in: call.calledExpression) else { return failNestedStatement() }
                recordAlgorithmSourceDiagnostic(named: sourceName, source: call)
                return failNestedStatement()
            }
            if let invalidPlacement = construct.invalidPlacement {
                recordInvalidAlgorithmPlacement(
                    invalidPlacement,
                    named: AlgorithmSourceConstruct.referenceName(in: call.calledExpression) ?? "Algorithm declaration",
                    source: call
                )
                return failNestedStatement()
            }
            guard let parsed = planAlgorithmStatement(call, construct: construct, scope: block.scope)
            else { return fail(block) }
            next = parsed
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
        guard let (lhs, rhs) = StructModelSyntax.splitAssignment(expression) else { return nil }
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
        _ declaration: VariableDeclSyntax, scope: TypedFacadeScope, primitives: ModelPrimitiveBindings?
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
        _ expression: ExprSyntax, scope: TypedFacadeScope, primitives: ModelPrimitiveBindings?
    ) throws(SourceParseDiagnostic) -> ExprSyntax? {
        try (primitives ?? .init(model: nil)).oneOfArgument(in: expression) { scope.containsBinding(named: $0) }
    }

    /// The members `#oneOf(s)` chooses among, for any Swift collection `s`: a set as it is, a range of integers as
    /// the formal range, an array as the set of its elements.
    func choiceDomain(_ syntax: ExprSyntax, scope: TypedFacadeScope) -> (domain: StateExpr, element: CompiledValueType)? {
        guard let value = decodeTypedFacadeValue(syntax, scope: scope) else { return nil }
        if case .integerRange = value { return (value, .int) }
        switch typedFacadeValueType(syntax, scope: scope) {
        case .set(let element)? where element.resolved:
            return (value, element)
        case .array(let element)? where element.resolved:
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

    private func parseAlgorithmLeaf(
        _ call: FunctionCallExprSyntax,
        construct: AlgorithmSourceConstruct,
        scope: TypedFacadeScope
    ) -> AlgorithmStatementModel? {
        switch construct {
        case .whenCondition:
            guard call.arguments.count == 1, call.arguments.first?.label == nil, call.trailingClosure == nil,
                  call.additionalTrailingClosures.isEmpty, let expression = call.arguments.first?.expression,
                  let condition = decodeAlgorithmStateExpression(expression, scope: scope)
            else { return nil }
            return .when(condition)
        case .assert:
            guard call.arguments.count == 1, call.arguments.first?.label == nil,
                  call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
                  let expression = call.arguments.first?.expression,
                  let condition = decodeAlgorithmStateExpression(expression, scope: scope)
            else { return nil }
            return .assert(condition)
        case .assign:
            if call.arguments.count == 2,
               let targetArgument = call.arguments.first, targetArgument.label == nil,
               let readArgument = call.arguments.last, readArgument.label?.text == "to",
               call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
               let copy = parseCopyAssignment(targetArgument.expression, readArgument.expression, scope: scope) {
                return copy
            }
            let targetSyntax: ExprSyntax?
            let valueSyntax: ExprSyntax?
            if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
               member.declName.baseName.sourceIdentifierName == "swapAt" {
                // A swap assigns the receiver the sequence with two elements exchanged.
                guard call.arguments.count == 2, call.arguments.allSatisfy({ $0.label == nil }),
                      call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
                      let receiver = member.base, case .array(let element) = typedFacadeValueType(receiver, scope: scope),
                      let target = algorithmTarget(receiver, scope: scope),
                      let first = call.arguments.first.flatMap({
                          typedSelection(of: target.expression, type: .array(element), at: $0.expression, scope: scope)
                      }),
                      let second = call.arguments.last.flatMap({
                          typedSelection(of: target.expression, type: .array(element), at: $0.expression, scope: scope)
                      })
                else { return nil }
                return .set(target: target, value: .tupleSwapping(target.expression, first.selector, second.selector))
            }
            if let member = call.calledExpression.as(MemberAccessExprSyntax.self) {
                guard call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
                let update = AlgorithmSourceConstruct.collectionUpdateExpressions[member.declName.baseName.sourceIdentifierName]
                if decodesHelperBody, call.arguments.count == 1, let argument = call.arguments.first, argument.label != nil,
                   let receiver = member.base, case .array(let element) = typedFacadeValueType(receiver, scope: scope),
                   let target = algorithmTarget(receiver, scope: scope) {
                    switch (update, argument.label?.text) {
                    case ("removing", "at"):
                        guard let selection = typedSelection(of: target.expression, type: .array(element),
                            at: argument.expression, scope: scope) else { return nil }
                        return .set(target: target, value: .tupleRemoving(target.expression, selection.selector))
                    case ("appending", "contentsOf"):
                        guard case .array = typedFacadeValueType(argument.expression, scope: scope),
                              let batch = decodeTypedFacadeValue(argument.expression, scope: scope, expectedType: .array(element))
                        else { return nil }
                        return .set(target: target, value: .tupleConcatenate(target.expression, batch))
                    default: break
                    }
                }
                if let update, ["updatingValue", "removingValue"].contains(update) {
                    guard let receiver = member.base, let target = algorithmTarget(receiver, scope: scope),
                          let value = decodeDictionaryKeyChange(update, base: target.expression, arguments: call.arguments,
                            type: typedFacadeValueType(receiver, scope: scope), scope: scope)
                    else { return nil }
                    return .set(target: target, value: value)
                }
                guard call.arguments.count == 1, call.arguments.first?.label == nil else { return nil }
                targetSyntax = member.base
                valueSyntax = call.arguments.first?.expression
                if let name = update {
                    guard let receiver = member.base, let target = algorithmTarget(receiver, scope: scope),
                          let valueSyntax, let value = decodeCollectionUpdate(name, base: target.expression,
                            operand: valueSyntax, type: typedFacadeValueType(receiver, scope: scope), scope: scope)
                    else { return nil }
                    return .set(target: target, value: value)
                }
            } else {
                targetSyntax = call.arguments.first?.expression
                valueSyntax = call.arguments.first(where: { $0.label?.text == "to" })?.expression
            }
            guard let targetSyntax, let valueSyntax else { return nil }
            return parseValueAssignment(targetSyntax, valueSyntax, scope: scope)
        case .call:
            guard let target = procedureName(call.arguments.first?.expression, construct: "Call") else { return nil }
            let arguments = call.arguments.dropFirst().compactMap { argument in
                decodeAlgorithmStateExpression(argument.expression, scope: scope)
            }
            guard arguments.count == call.arguments.count - 1 else {
                algorithmParseFailure = "Call '\(target)' has an argument that is not a formal expression."
                return nil
            }
            return .call(target: target, arguments: arguments)
        case .return:
            guard call.arguments.isEmpty else {
                algorithmParseFailure = "Return takes no arguments."
                return nil
            }
            return .return
        case .stop:
            return .stop
        case .skip:
            return .skip
        default:
            return nil
        }
    }

    private func planAlgorithmStatement(
        _ call: FunctionCallExprSyntax,
        construct: AlgorithmSourceConstruct,
        scope: TypedFacadeScope
    ) -> AlgorithmStatementParse? {
        switch construct {
        case .ifElse:
            return planConditional(call, scope: scope)
        case .either:
            return planEither(call, scope: scope)
        case .choose:
            guard let closure = call.trailingClosure,
                  !call.arguments.isEmpty
            else { return nil }
            let choices = closureParameterNames(in: closure)
            guard choices.count == call.arguments.count else { return nil }
            let domains = call.arguments.map(\.expression).compactMap { syntax -> StateExpr? in
                finiteAlgorithmDomain(syntax).map { .setLiteral($0.values.map(StateExpr.value)) }
                    ?? parseIntegerClosedRange(syntax).map { .integerRange(.int($0.lowerBound), .int($0.upperBound)) }
            }
            guard domains.count == choices.count else { return nil }
            let replacements = choices.indices.map { structuralBinderName(.statement, of: call, ordinal: $0) }
            let choiceBindings = choices.indices.map { index in
                (sourceName: choices[index], value: StateExpr.variable(replacements[index]))
            }
            return .body(closure.statements, scope.extending(bindings: choiceBindings)) { body in
                var nested = body
                for index in choices.indices.reversed() {
                    nested = [.choose(variable: replacements[index], domain: domains[index], nested)]
                }
                return .complete(nested[0])
            }
        case .with:
            guard let closure = call.trailingClosure
            else { return nil }
            let sources = call.arguments.compactMap { algorithmWithSource($0.expression, scope: scope) }
            guard sources.count == call.arguments.count else { return nil }
            let selectedShapes = call.arguments.map {
                typedFacadeValueType($0.expression, scope: scope)?.selectedElement
            }
            let bindings = closureParameterNames(in: closure)
            switch (sources.count, bindings.count) {
            case (1, 1):
                let replacement = structuralBinderName(.statement, of: call)
                let boundScope = scope.extending(binding: bindings[0], to: .variable(replacement), shape: selectedShapes[0])
                return .body(closure.statements, boundScope) { .complete(.with(variable: replacement, source: sources[0], $0)) }
            case (1, 2):
                // `With(SetExpr<Pair<A, B>>) { first, second in ... }` is
                // PlusCal's `with <<first, second>> \in Pairs`. Keep one
                // formal selection, then bind both tuple positions inside its
                // scope so every source path retains the same tuple binding.
                let tupleBinding = structuralBinderName(.statement, of: call)
                let firstBinding = structuralBinderName(.statement, of: call, ordinal: 1)
                let secondBinding = structuralBinderName(.statement, of: call, ordinal: 2)
                let pairScope = scope.extending(bindings: [
                        (sourceName: bindings[0], value: .variable(firstBinding)),
                        (sourceName: bindings[1], value: .variable(secondBinding))
                    ])
                return .body(closure.statements, pairScope) { body in
                    let second = AlgorithmStatementModel.letBinding(variable: .local(secondBinding),
                        value: .tupleAccess(.variable(tupleBinding), 2), body)
                    let first = AlgorithmStatementModel.letBinding(variable: .local(firstBinding),
                        value: .tupleAccess(.variable(tupleBinding), 1), [second])
                    return .complete(.with(variable: tupleBinding, source: sources[0], [first]))
                }
            default:
                guard sources.count == bindings.count, (1...4).contains(sources.count) else {
                    algorithmParseFailure = "What failed: With binding pattern. Where: With closure. "
                        + "Expected one binding, a two-member Pair pattern, or one formal source per binding (up to four); "
                        + "found \(bindings.count) binding(s) and \(sources.count) source(s). "
                        + "Next safe action: use independent With sources or a Pair."
                    return nil
                }
                let replacements = bindings.indices.map { structuralBinderName(.statement, of: call, ordinal: $0) }
                var boundScope = scope
                for (index, binding) in bindings.enumerated() {
                    boundScope = boundScope.extending(binding: binding,
                        to: .variable(replacements[index]),
                        shape: selectedShapes[index])
                }
                return .body(closure.statements, boundScope) { body in
                    var nested = body
                    for index in bindings.indices.reversed() {
                        nested = [.with(variable: replacements[index], source: sources[index], nested)]
                    }
                    return .complete(nested[0])
                }
            }
        case .letBinding:
            guard let valueSyntax = call.arguments.first?.expression,
                  let value = decodeAlgorithmStateExpression(valueSyntax, scope: scope),
                  let closure = call.trailingClosure,
                  let bound = closureParameterNames(in: closure).first
            else { return nil }
            let replacement = structuralBinderName(.statement, of: call)
            let shape = typedFacadeValueType(valueSyntax, scope: scope)
            let boundScope = scope.extending(binding: bound, to: .variable(replacement), shape: shape)
            return .body(closure.statements, boundScope) { .complete(.letBinding(variable: .local(replacement), value: value, $0)) }
        default:
            return parseAlgorithmLeaf(call, construct: construct, scope: scope)
                .map(AlgorithmStatementParse.complete)
        }
    }

    private func planConditional(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> AlgorithmStatementParse? {
        var calls = [call]
        var first = call
        while let member = first.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "ElseIf",
              let previous = member.base?.as(FunctionCallExprSyntax.self) {
            calls.append(previous)
            first = previous
        }
        guard AlgorithmSourceConstruct.referenceName(in: first.calledExpression) == "If" else { return nil }
        let ordered = Array(calls.reversed())
        var arms: [(StateExpr, [AlgorithmStatementModel])] = []

        func nextArm(_ index: Int) -> AlgorithmStatementParse? {
            let arm = ordered[index]
            guard let argument = arm.arguments.first, argument.label == nil,
                  let condition = decodeAlgorithmStateExpression(argument.expression, scope: scope),
                  let closure = arm.trailingClosure else { return nil }
            return .body(closure.statements, scope) { statements in
                arms.append((condition, statements))
                let extra = arm.arguments.dropFirst()
                guard extra.allSatisfy({ $0.label?.text == "else" }),
                      arm.additionalTrailingClosures.allSatisfy({ $0.label.text == "else" }),
                      extra.count + arm.additionalTrailingClosures.count <= 1 else { return nil }
                if !extra.isEmpty || !arm.additionalTrailingClosures.isEmpty {
                    guard arms.count == ordered.count,
                          let fallback = arm.additionalTrailingClosures.first?.closure ?? extra.first?.expression.as(ClosureExprSyntax.self)
                    else { return nil }
                    return .body(fallback.statements, scope) { .complete(.conditional(arms, otherwise: $0)) }
                }
                if arms.count < ordered.count { return nextArm(index + 1) }
                return .complete(.conditional(arms, otherwise: []))
            }
        }
        return nextArm(0)
    }

    private struct SwiftIfConditions {
        let predicate: StateExpr
        let choices: [(variable: String, source: StateExpr)]
        let observesChoice: Bool

        func branch(_ body: [AlgorithmStatementModel], otherwise fallback: [AlgorithmStatementModel]) -> AlgorithmStatementModel {
            choices.reversed().reduce(.ifElse(predicate, body, fallback)) { branch, choice in
                .with(variable: choice.variable, source: choice.source, [branch])
            }
        }
    }

    private func parseSwiftIfConditions(
        _ elements: ConditionElementListSyntax, scope: TypedFacadeScope, primitives: ModelPrimitiveBindings?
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
            guard let predicate = decodeAlgorithmStateExpression(syntax, scope: scope) else {
                rejectActionStatement(element, "An `if` in a step tests Boolean conditions; it binds no value.")
                return nil
            }
            prefix = prefix.map { .and($0, predicate) } ?? predicate
            observesChoice = observesChoice || scope.dependsOnChoice(predicate)
        }
        guard let prefix else { return nil }
        return .init(predicate: prefix, choices: choices, observesChoice: observesChoice)
    }

    /// Keep a later arm's choices inside the preceding arm's fallback.
    private func planIfStatement(
        _ statement: IfExprSyntax, scope: TypedFacadeScope, primitives: ModelPrimitiveBindings?
    ) -> AlgorithmStatementParse? {
        var arms: [(SwiftIfConditions, [AlgorithmStatementModel])] = []

        // Record which arm a choice reached without evaluating its condition again.
        func marked(_ statements: [AlgorithmStatementModel], at site: TokenSyntax,
                    through end: some SyntaxProtocol) -> [AlgorithmStatementModel] {
            guard let offset = locateArm(site, from: site, through: end) else { return statements }
            return [.when(.bool(true), armOffset: offset)] + statements
        }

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
                let selected = observesChoice ? marked(statements, at: arm.ifKeyword, through: arm.conditions) : statements
                arms.append((conditions, selected))
                switch arm.elseBody {
                case .ifExpr(let next)?: return nextArm(next, followsChoice: observesChoice)
                case .codeBlock(let fallback)?:
                    return .body(fallback.statements, scope) { statements in
                        let branch = observesChoice
                            ? arm.elseKeyword.map { marked(statements, at: $0, through: $0) } ?? statements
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
        guard let subject = decodeAlgorithmStateExpression(choice.subject, scope: scope) else { return nil }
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

    private func planEither(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> AlgorithmStatementParse? {
        if call.arguments.isEmpty, call.additionalTrailingClosures.isEmpty, let alternatives = call.trailingClosure {
            var items = alternatives.statements.makeIterator()
            var branches: [[AlgorithmStatementModel]] = []

            func nextBranch() -> AlgorithmStatementParse? {
                guard let item = items.next() else {
                    guard branches.count >= 2, alternatives.signature == nil else {
                        algorithmSourceDiagnostic = .init(message: "Give Either at least two When alternatives.", source: alternatives)
                        return nil
                    }
                    return .complete(.guardedChoice(branches[0], branches[1], remaining: Array(branches.dropFirst(2))))
                }
                guard let branch = item.item.as(FunctionCallExprSyntax.self),
                      AlgorithmSourceConstruct(branch.calledExpression) == .choiceArm,
                      let body = branch.trailingClosure, body.signature == nil,
                      branch.additionalTrailingClosures.isEmpty, !branch.arguments.isEmpty,
                      branch.arguments.allSatisfy({ $0.label == nil }) else {
                    algorithmSourceDiagnostic = .init(message: "Each alternative in Either needs a When condition and a body.", source: item)
                    return nil
                }
                var guards: [AlgorithmStatementModel] = []
                for argument in branch.arguments {
                    guard let predicate = decodeAlgorithmStateExpression(argument.expression, scope: scope) else { return nil }
                    guards.append(.when(predicate, armOffset: guards.isEmpty ? locateArm(branch) : nil))
                }
                return .body(body.statements, scope) { updates in
                    branches.append(guards + updates)
                    return nextBranch()
                }
            }
            return nextBranch()
        }
        guard let first = call.trailingClosure else { return nil }
        return .body(first.statements, scope) { first in
            guard let second = call.additionalTrailingClosures.first?.closure
                ?? call.arguments.first(where: { $0.label?.text == "or" })?.expression.as(ClosureExprSyntax.self)
            else { return nil }
            return .body(second.statements, scope) { .complete(.either(first, $0)) }
        }
    }

    private func algorithmWithSource(
        _ syntax: ExprSyntax,
        scope: TypedFacadeScope
    ) -> StateExpr? {
        finiteAlgorithmDomain(syntax).map { domain in
            StateExpr.setLiteral(domain.values.map(StateExpr.value))
        } ?? decodeAlgorithmStateExpression(syntax, scope: scope)
    }

    private func decodeAlgorithmStateExpression(
        _ syntax: ExprSyntax,
        scope: TypedFacadeScope
    ) -> StateExpr? {
        decodeTypedFacadeValue(syntax, scope: scope)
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
           let target = algorithmTarget(base, scope: scope) {
            let name = access.declName.baseName.sourceIdentifierName
            if let field = type.recordFields?.first(where: { $0.name == name }) { return .field(target, field.name) }
        }
        if let access = expression.as(MemberAccessExprSyntax.self),
           access.declName.baseName.sourceIdentifierName == "algorithmLValue",
           let base = access.base?.as(DeclReferenceExprSyntax.self) {
            if let bound = scope.value(for: base) {
                guard case .variable(let root) = bound else { return nil }
                return .root(root)
            }
            return .root(base.baseName.sourceIdentifierName)
        }
        return nil
    }

    private func procedureName(_ expression: ExprSyntax?, construct: String) -> String? {
        if let name = registeredStringEnumCase(expression) { return name }
        guard let expression,
              let access = expression.as(MemberAccessExprSyntax.self),
              let type = access.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName else {
            let source = expression?.description.trimmingCharacters(in: .whitespacesAndNewlines) ?? "missing"
            algorithmParseFailure = "\(construct) procedure name '\(source)' must be a qualified enum case."
            return nil
        }
        guard let definition = enumDefinition(named: type) else {
            algorithmParseFailure = "\(construct) procedure-name enum '\(type)' is not registered."
            return nil
        }
        let member = access.declName.baseName.sourceIdentifierName
        guard let value = definition.value(named: member) else {
            algorithmParseFailure = "\(construct) procedure name '\(member)' is not declared in registered enum '\(type)'."
            return nil
        }
        algorithmParseFailure = "\(construct) procedure name '\(type).\(member)' must have a String raw value; found \(value)."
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
