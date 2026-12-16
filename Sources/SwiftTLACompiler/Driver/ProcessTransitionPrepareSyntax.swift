import SwiftSyntax
import SwiftTLA

extension ProcessTransitionValidation {
    static func prepareType(_ edge: NativeProcessTransitionPlan.Edge) -> [String] {
        ["_TurnPreparation", "<", "_Process0", ",", marker(edge.from), ",", marker(edge.to), ">"]
    }

    static func validatePrepare(
        _ prepare: FunctionDeclSyntax, step: FunctionDeclSyntax, edge: NativeProcessTransitionPlan.Edge, action: ActionID,
        counter: String, variables: [GeneratedMachineAPI.Variable], slots: [VariableID: String]
    ) throws {
        let controlType = ["inout", "CheckingContext", "<", "CheckingRegisters", ">", "?"]
        let armType = ["inout"] + nativeIntTypeTokens + ["?"]
        let signature = ["(", "from", "state", ":", "Snapshot", ",", "freshness", ":"] + freshnessType
            + [",", "checking", "context", ":"] + controlType + [",", "entering", "arm", ":"] + armType + [")", "throws", "->"]
        guard prepare.modifiers.map(\.name.text) == ["private", "static"], tokens(prepare.signature) == signature + prepareType(edge),
              prepare.genericParameterClause == nil, prepare.genericWhereClause == nil,
              let body = prepare.body, body.statements.count == edge.writtenFields.count + 3 else {
            throw invalid("preparation must return only the edge authorized for this call", at: prepare)
        }
        let statements = Array(body.statements)
        let entryGuard = try requiredGuard(statements[0])
        guard let entry = call(entryGuard, named: "_nativeEqual", labels: [nil, nil], root: "SwiftTLA"),
              entry.arguments.map({ tokens($0.expression) }) == [["state", ".", counter], [marker(edge.from), ".", "location"]] else {
            throw invalid("preparation must test the actual counter against the authored entry", at: entryGuard)
        }
        let written = variables.filter { edge.writtenFields.contains($0.id) }
        guard written.count == edge.writtenFields.count else { throw invalid("preparation has an unknown state destination", at: prepare) }
        for (statement, field) in zip(statements.dropFirst().dropLast(2), written) {
            guard let slot = slots[field.id], let copy = localBinding(statement, name: slot, specifier: "var"),
                  copy.typeAnnotation == nil, let value = copy.initializer?.value, readsPublicField(value, named: field.argumentLabel) else {
                throw invalid("preparation must copy each written field from its own entry value", at: statement)
            }
        }
        let payloadGuard = try requiredGuard(statements[statements.count - 2])
        try validatePayloadCall(payloadGuard, step: step, edge: edge, action: action, variables: variables, slots: slots, counter: counter)
        guard let returned = statements.last?.item.as(ReturnStmtSyntax.self)?.expression,
              let completed = bareCaseCall(returned, named: "completed", labels: [nil]),
              let transition = completed.arguments.first?.expression,
              let factory = bareCaseCall(transition, named: "complete\(action.ordinal)", labels: ["state", "entry", "freshness"]) else {
            throw invalid("preparation must call the factory for this authored turn", at: prepare)
        }
        let arguments = Array(factory.arguments)
        guard FieldIdentityProjection.directName(arguments[1].expression, "state"),
              FieldIdentityProjection.directName(arguments[2].expression, "freshness"),
              let state = call(arguments[0].expression, named: "State", labels: variables.map { Optional($0.argumentLabel) }) else {
            throw invalid("preparation must retain every field, the original entry and its freshness", at: transition)
        }
        for (argument, field) in zip(state.arguments, variables) {
            let exact = edge.writtenFields.contains(field.id)
                ? slots[field.id].map { FieldIdentityProjection.directName(argument.expression, $0) } == true
                : readsPublicField(argument.expression, named: field.argumentLabel)
            guard exact else { throw invalid("preparation must retain the actual value of field '\(field.argumentLabel)'", at: argument) }
        }
    }

    private static func validatePayloadCall(
        _ expression: ExprSyntax, step: FunctionDeclSyntax, edge: NativeProcessTransitionPlan.Edge, action: ActionID,
        variables: [GeneratedMachineAPI.Variable], slots: [VariableID: String], counter: String
    ) throws {
        guard step.modifiers.map(\.name.text) == ["private", "static"],
              let attempt = expression.as(TryExprSyntax.self), attempt.questionOrExclamationMark == nil else {
            throw invalid("preparation must run the checked step before authorizing a successor", at: expression)
        }
        let parameters = step.signature.parameterClause.parameters
        let labels: [String?] = parameters.map { $0.firstName.text == "_" ? nil : $0.firstName.text }
        guard let invocation = call(attempt.expression, named: "_step\(action.ordinal)", labels: labels, root: "Self") else {
            throw invalid("preparation must invoke the step for its authored call", at: expression)
        }
        let publicBySlot = Dictionary(uniqueKeysWithValues: variables.compactMap { field in slots[field.id].map { ($0, field) } })
        var seenFields: Set<VariableID> = []
        for (parameter, argument) in zip(parameters, invocation.arguments) {
            if let local = parameter.secondName?.text, let field = publicBySlot[local] {
                let inoutWrite = edge.writtenFields.contains(field.id)
                let supply = inoutWrite
                    ? tokens(argument.expression) == ["&", local] : readsPublicField(argument.expression, named: field.argumentLabel)
                guard parameter.firstName.text == "_", seenFields.insert(field.id).inserted, supply,
                      (tokens(parameter.type).first == "inout") == inoutWrite else {
                    throw invalid("the step must consume the original field or its exact prepared copy", at: argument)
                }
            } else {
                let label = parameter.firstName.text
                let legitimate = (label == "checking" && tokens(argument.expression) == ["&", "context"])
                    || (label == "entering" && tokens(argument.expression) == ["&", "arm"])
                guard legitimate else { throw invalid("the prepared step must not read or write the physical counter", at: argument) }
            }
        }
        guard edge.writtenFields.isSubset(of: seenFields),
              let body = step.body, !tokens(body).contains(counter) else {
            throw invalid("the prepared step must update every expected field and leave the counter to commit", at: step)
        }
    }

    static func localBinding(_ statement: CodeBlockItemSyntax, name: String, specifier: String = "let") -> PatternBindingSyntax? {
        guard let declaration = statement.item.as(VariableDeclSyntax.self), declaration.bindingSpecifier.text == specifier,
              declaration.modifiers.isEmpty, declaration.attributes.isEmpty, declaration.bindings.count == 1,
              let binding = declaration.bindings.first, binding.accessorBlock == nil,
              binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == name else { return nil }
        return binding
    }

    private static func requiredGuard(_ item: CodeBlockItemSyntax) throws -> ExprSyntax {
        guard let predicate = item.item.as(GuardStmtSyntax.self), predicate.conditions.count == 1,
              case .expression(let condition)? = predicate.conditions.first?.condition,
              predicate.body.statements.count == 1, let returned = predicate.body.statements.first?.item.as(ReturnStmtSyntax.self)?.expression,
              tokens(returned) == [".", "disabled"] else { throw invalid("a failed preparation guard must disable this turn", at: item) }
        return condition
    }

    private static func readsPublicField(_ expression: ExprSyntax, named name: String) -> Bool {
        guard let member = expression.as(MemberAccessExprSyntax.self), member.declName.argumentNames == nil,
              member.declName.baseName.text.filter({ $0 != "`" }) == name, let base = member.base else { return false }
        return FieldIdentityProjection.qualified(base, root: "state", member: "state")
    }

    static func bareCaseCall(_ expression: ExprSyntax, named name: String, labels: [String?]) -> FunctionCallExprSyntax? {
        guard let call = expression.as(FunctionCallExprSyntax.self), call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              call.arguments.map({ $0.label?.text }) == labels, let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.base == nil, member.declName.baseName.text == name, member.declName.argumentNames == nil else { return nil }
        return call
    }
}
