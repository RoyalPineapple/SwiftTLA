import SwiftSyntax
import SwiftTLA

/// The public selection, resolver binder and typed argument consumed by one executable step.
struct FieldIdentityParameterSyntax {
    let source: NativeFieldIdentityPlan.Parameter
    let action: ActionID

    var raw: String { source.local }
    var site: String { source.site(in: action) }
    var captured: String { "_fieldArgument0" }

    func typedParameter(_ parameter: FunctionParameterSyntax) -> Bool {
        parameter.firstName.text == raw && parameter.secondName == nil && parameter.defaultValue == nil
            && parameter.type.tokens(viewMode: .sourceAccurate).map(\.text) == ["SwiftTLA", ".", "_NativeFieldValue", "<", site, ">"]
    }

    func validateSite(in machine: StructDeclSyntax) throws {
        let sites = machine.memberBlock.members.compactMap { $0.decl.as(EnumDeclSyntax.self) }.filter { $0.name.text == site }
        guard sites.count == 1, let declaration = sites.first, declaration.modifiers.map(\.name.text) == ["private"],
              declaration.attributes.isEmpty, declaration.genericParameterClause == nil, declaration.genericWhereClause == nil,
              declaration.inheritanceClause?.inheritedTypes.map({ tokens($0.type) }) == [["SwiftTLA", ".", "_NativeActionArgument"]],
              declaration.memberBlock.members.count == 1,
              let alias = declaration.memberBlock.members.first?.decl.as(TypeAliasDeclSyntax.self),
              alias.name.text == "Value", alias.attributes.isEmpty, alias.modifiers.isEmpty,
              alias.genericParameterClause == nil, alias.genericWhereClause == nil, tokens(alias.initializer.value) == nativeIntTypeTokens else {
            throw FieldIdentityProjection.invalid("typed action argument must retain its authored parameter and type", at: machine)
        }
    }

    func matches(_ expression: ExprSyntax, actionName: String) -> Bool {
        guard let call = expression.as(FunctionCallExprSyntax.self), let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.base == nil, member.declName.argumentNames == nil,
              sameName(member.declName.baseName.text, actionName),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty, call.arguments.count == 1,
              let argument = call.arguments.first, let label = argument.label,
              sameName(label.text, source.source.label),
              let expression = argument.expression.as(PatternExprSyntax.self),
              let binding = expression.pattern.as(ValueBindingPatternSyntax.self), binding.bindingSpecifier.text == "let",
              let identifier = binding.pattern.as(IdentifierPatternSyntax.self) else { return false }
        return identifier.identifier.text == raw
    }

    func selectedSetup(_ statements: ArraySlice<CodeBlockItemSyntax>, rejecting rejection: Rejection) -> Bool {
        guard statements.count == 2, let first = statements.first, let second = statements.last else { return false }
        return membershipGuard(first, rejection: rejection) && capture(second)
    }

    func validateVisitorDispatch(
        _ functions: [FunctionDeclSyntax], actionName: String, visitorName: String, in machine: StructDeclSyntax
    ) throws {
        let routers = functions.filter { declaration in
            let parameters = declaration.signature.parameterClause.parameters
            return declaration.name.text == "_visitSuccessors" && parameters.count == 3 && parameters.first?.firstName.text == "for"
        }
        guard routers.count == 1, let router = routers.first, router.modifiers.map(\.name.text) == ["private"],
              let first = router.signature.parameterClause.parameters.first, first.secondName?.text == "action",
              tokens(first.type) == ["Action"], let body = router.body, body.statements.count == 1,
              let dispatch = body.statements.first.flatMap(FieldIdentityProjection.expression)?.as(SwitchExprSyntax.self),
              FieldIdentityProjection.directName(dispatch.subject, "action") else {
            throw FieldIdentityProjection.invalid("typed visitor must select its authored public argument", at: machine)
        }
        let branches = dispatch.cases.compactMap { $0.as(SwitchCaseSyntax.self) }
            .filter { FieldIdentityProjection.matches($0, action: actionName, parameter: self) }
        guard branches.count == 1, let branch = branches.first, branch.statements.count == 3 else {
            throw FieldIdentityProjection.invalid("typed visitor must bind its authored case and payload label", at: router)
        }
        let statements = Array(branch.statements)
        guard selectedSetup(statements.prefix(2), rejecting: .empty),
              let returned = statements[2].item.as(ReturnStmtSyntax.self)?.expression,
              let invocation = checkedCall(returned),
              FieldIdentityProjection.qualified(invocation.calledExpression, root: "Self", member: visitorName),
              invocation.arguments.map({ $0.label?.text }) == ["from", raw, "checking", nil] else {
            throw FieldIdentityProjection.invalid("typed visitor must forward the selected action argument after membership", at: branch)
        }
        let arguments = Array(invocation.arguments)
        guard FieldIdentityProjection.directName(arguments[0].expression, "_execution"),
              FieldIdentityProjection.directName(arguments[1].expression, captured),
              let context = arguments[2].expression.as(InOutExprSyntax.self),
              FieldIdentityProjection.directName(context.expression, "context"),
              FieldIdentityProjection.directName(arguments[3].expression, "visit") else {
            throw FieldIdentityProjection.invalid("typed visitor must forward its checked argument to the selected step", at: branch)
        }
    }

    enum Rejection {
        case noSuccessor
        case empty
        case disabled
    }

    private func membershipGuard(_ statement: CodeBlockItemSyntax, rejection: Rejection) -> Bool {
        guard let syntax = statement.item.as(GuardStmtSyntax.self),
              syntax.conditions.count == 1, case .expression(let condition)? = syntax.conditions.first?.condition,
              let call = checkedCall(condition), FieldIdentityProjection.libraryCall(call, named: "_nativeRangeContains"),
              call.arguments.count == 2, call.arguments.allSatisfy({ $0.label == nil }),
              let bounds = call.arguments.first?.expression.as(FunctionCallExprSyntax.self),
              FieldIdentityProjection.libraryCall(bounds, named: "_nativeIntegerRangeBounds"), hasBounds(bounds),
              let candidate = call.arguments.last?.expression, FieldIdentityProjection.directName(candidate, raw),
              syntax.body.statements.count == 1, let failure = syntax.body.statements.first else { return false }

        switch rejection {
        case .noSuccessor:
            guard let thrown = failure.item.as(ThrowStmtSyntax.self) else { return false }
            return FieldIdentityProjection.qualified(thrown.expression, root: "GeneratedMachineError", member: "noMatchingSuccessor")
        case .empty:
            return failure.item.as(ReturnStmtSyntax.self)?.expression?.as(ArrayExprSyntax.self)?.elements.isEmpty == true
        case .disabled:
            return failure.item.as(ReturnStmtSyntax.self)?.expression.map(tokens) == ["false"]
        }
    }

    private func hasBounds(_ call: FunctionCallExprSyntax) -> Bool {
        call.arguments.count == 2 && call.arguments.allSatisfy { $0.label == nil }
            && call.arguments.map { tokens($0.expression) } == [[String(source.source.bounds.lowerBound)], [String(source.source.bounds.upperBound)]]
    }

    private func capture(_ statement: CodeBlockItemSyntax) -> Bool {
        guard let variable = statement.item.as(VariableDeclSyntax.self), variable.attributes.isEmpty, variable.modifiers.isEmpty,
              variable.bindingSpecifier.text == "let", variable.bindings.count == 1, let binding = variable.bindings.first,
              binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == captured,
              binding.typeAnnotation == nil, binding.accessorBlock == nil,
              let call = binding.initializer?.value.as(FunctionCallExprSyntax.self),
              FieldIdentityProjection.libraryCall(call, named: "_nativeCaptureActionArgument"),
              call.arguments.count == 2, let input = call.arguments.first, input.label == nil,
              let marker = call.arguments.last, marker.label?.text == "at" else { return false }
        return FieldIdentityProjection.directName(input.expression, raw) && tokens(marker.expression) == [site, ".", "self"]
    }

    private func checkedCall(_ expression: ExprSyntax) -> FunctionCallExprSyntax? {
        let ungrouped: ExprSyntax
        if let group = expression.as(TupleExprSyntax.self), group.elements.count == 1,
           let element = group.elements.first, element.label == nil, element.trailingComma == nil {
            ungrouped = element.expression
        } else {
            ungrouped = expression
        }
        guard let attempt = ungrouped.as(TryExprSyntax.self), attempt.questionOrExclamationMark == nil,
              let call = attempt.expression.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              call.additionalTrailingClosures.isEmpty else { return nil }
        return call
    }

    private func sameName(_ lhs: String, _ rhs: String) -> Bool {
        lhs.utf8.filter { $0 != 96 }.elementsEqual(rhs.utf8.filter { $0 != 96 })
    }

    private func tokens(_ syntax: some SyntaxProtocol) -> [String] {
        syntax.tokens(viewMode: .sourceAccurate).map(\.text)
    }
}

extension FieldIdentityParameterSyntax {
    func validateEnabledness(
        in functions: [FunctionDeclSyntax], step: FunctionDeclSyntax, required: Bool, machine: StructDeclSyntax
    ) throws {
        let name = "_isEnabled\(action.ordinal)"
        let candidates = functions.filter { $0.name.text == name }
        if candidates.isEmpty && !required { return }
        let wrapper = candidates.first { $0.signature.parameterClause.parameters.count == 2 }
        let implementation = candidates.first { $0.signature.parameterClause.parameters.count == 3 }
        guard candidates.count == 2, let wrapper, let implementation,
              enablednessSignature(wrapper, checking: false), enablednessSignature(implementation, checking: true),
              enablednessWrapper(wrapper, forwardsTo: name), let body = implementation.body, body.statements.count == 3 else {
            throw FieldIdentityProjection.invalid("typed enabledness must forward the selected input to its checking overload", at: machine)
        }
        let statements = Array(body.statements)
        let stepName = step.name.text
        let checking = step.signature.parameterClause.parameters.last?.firstName.text == "checking" ? "context" : nil
        guard enablednessSelection(statements[0], step: stepName, checking: checking),
              enablednessEnumeration(statements[1], step: stepName, checking: checking), returns(statements[2], false) else {
            throw FieldIdentityProjection.invalid("typed enabledness must check membership and forward the selected action argument", at: body)
        }
    }

    private func enablednessSignature(_ function: FunctionDeclSyntax, checking: Bool) -> Bool {
        let values = Array(function.signature.parameterClause.parameters)
        guard function.modifiers.map(\.name.text) == ["private", "static"], values.count == (checking ? 3 : 2),
              values.map(\.firstName.text) == (checking ? ["in", "for", "checking"] : ["in", "for"]),
              values.compactMap({ $0.secondName?.text }) == (checking ? ["state", "selected", "context"] : ["state", "selected"]),
              tokens(values[0].type) == ["Snapshot"], values[0].defaultValue == nil,
              tokens(values[1].type) == nativeIntTypeTokens + ["?"], values[1].defaultValue.map({ tokens($0.value) }) == ["nil"] else {
            return false
        }
        return !checking || tokens(values[2].type) == ["inout", "CheckingContext", "<", "CheckingRegisters", ">", "?"]
    }

    private func enablednessWrapper(_ function: FunctionDeclSyntax, forwardsTo name: String) -> Bool {
        guard let body = function.body?.statements, body.count == 2,
              let local = body.first?.item.as(VariableDeclSyntax.self), local.bindingSpecifier.text == "var",
              local.attributes.isEmpty, local.modifiers.isEmpty, local.bindings.count == 1, let binding = local.bindings.first,
              binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "context",
              binding.typeAnnotation.map({ tokens($0.type) }) == ["CheckingContext", "<", "CheckingRegisters", ">", "?"],
              binding.initializer == nil, binding.accessorBlock == nil,
              let returned = body.last?.item.as(ReturnStmtSyntax.self)?.expression,
              let call = checkedCall(returned), FieldIdentityProjection.directName(call.calledExpression, name),
              call.arguments.map({ $0.label?.text }) == ["in", "for", "checking"] else { return false }
        let args = Array(call.arguments)
        return FieldIdentityProjection.directName(args[0].expression, "state")
            && FieldIdentityProjection.directName(args[1].expression, "selected")
            && tokens(args[2].expression) == ["&", "context"]
    }

    private func enablednessSelection(_ statement: CodeBlockItemSyntax, step: String, checking: String?) -> Bool {
        guard let selected = FieldIdentityProjection.expression(statement)?.as(IfExprSyntax.self), selected.elseBody == nil,
              selected.conditions.count == 1, case .optionalBinding(let binding)? = selected.conditions.first?.condition,
              binds(binding, raw), let input = binding.initializer?.value, FieldIdentityProjection.directName(input, "selected"),
              selected.body.statements.count == 5 else { return false }
        let statements = Array(selected.body.statements)
        return selectedSetup(statements.prefix(2), rejecting: .disabled)
            && FieldIdentityProjection.typedState(statements[2], from: "state")
            && enabledStep(statements[3], step: step, checking: checking)
            && returns(statements[4], false)
    }

    private func enablednessEnumeration(_ statement: CodeBlockItemSyntax, step: String, checking: String?) -> Bool {
        guard let loop = statement.item.as(ForStmtSyntax.self), loop.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == raw,
              loop.whereClause == nil, let domain = checkedCall(loop.sequence),
              FieldIdentityProjection.libraryCall(domain, named: "_nativeIntegerRange"), hasBounds(domain),
              loop.body.statements.count == 4 else { return false }
        let statements = Array(loop.body.statements)
        return skipsDifferentArgument(statements[0]) && capture(statements[1])
            && FieldIdentityProjection.typedState(statements[2], from: "state")
            && enabledStep(statements[3], step: step, checking: checking)
    }

    private func skipsDifferentArgument(_ statement: CodeBlockItemSyntax) -> Bool {
        guard let filter = FieldIdentityProjection.expression(statement)?.as(IfExprSyntax.self), filter.elseBody == nil,
              filter.conditions.count == 2, filter.body.statements.count == 1,
              filter.body.statements.first?.item.as(ContinueStmtSyntax.self)?.label == nil,
              filter.body.statements.first?.item.is(ContinueStmtSyntax.self) == true else { return false }
        let conditions = Array(filter.conditions)
        guard case .optionalBinding(let binding) = conditions[0].condition, binds(binding, "selected"), binding.initializer == nil,
              case .expression(let condition) = conditions[1].condition,
              let negate = condition.as(PrefixOperatorExprSyntax.self), negate.operator.text == "!",
              let equal = negate.expression.as(FunctionCallExprSyntax.self),
              FieldIdentityProjection.libraryCall(equal, named: "_nativeEqual"),
              equal.arguments.count == 2, equal.arguments.allSatisfy({ $0.label == nil }) else { return false }
        return equal.arguments.first.map { FieldIdentityProjection.directName($0.expression, "selected") } == true
            && equal.arguments.last.map { FieldIdentityProjection.directName($0.expression, raw) } == true
    }

    private func enabledStep(_ statement: CodeBlockItemSyntax, step: String, checking: String?) -> Bool {
        guard let condition = FieldIdentityProjection.expression(statement)?.as(IfExprSyntax.self), condition.elseBody == nil,
              condition.conditions.count == 1, case .expression(let expression)? = condition.conditions.first?.condition,
              condition.body.statements.count == 1, let success = condition.body.statements.first else { return false }
        return FieldIdentityProjection.validStepCall(expression, step: step, context: checking, direct: false,
            parameter: self, payload: captured) && returns(success, true)
    }

    private func binds(_ binding: OptionalBindingConditionSyntax, _ name: String) -> Bool {
        binding.bindingSpecifier.text == "let" && binding.typeAnnotation == nil
            && binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == name
    }

    private func returns(_ statement: CodeBlockItemSyntax, _ value: Bool) -> Bool {
        statement.item.as(ReturnStmtSyntax.self)?.expression?.as(BooleanLiteralExprSyntax.self)?.literal.text == String(value)
    }
}
