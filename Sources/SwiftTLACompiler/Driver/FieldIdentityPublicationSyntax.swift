import SwiftSyntax

extension FieldIdentityProjection {
    static func validatePublications(
        of step: FunctionDeclSyntax, action: String, visitorName: String, in functions: [FunctionDeclSyntax],
        machine: StructDeclSyntax, directCommit: Bool, parameter: FieldIdentityParameterSyntax?
    ) throws {
        let stepName = step.name.text
        let checking = step.signature.parameterClause.parameters.last?.firstName.text == "checking"
        let routers = functions.filter { $0.name.text == "_commitSelected" }
        guard routers.count == 1, let router = routers.first,
              router.modifiers.map(\.name.text) == ["private", "mutating"],
              let actionParameter = router.signature.parameterClause.parameters.first,
              router.signature.parameterClause.parameters.count == 1,
              actionParameter.firstName.text == "_", actionParameter.secondName?.text == "action",
              actionParameter.type.trimmedDescription == "Action",
              let statements = router.body?.statements, statements.count == 1,
              let dispatch = statements.first.flatMap(expression)?.as(SwitchExprSyntax.self),
              directName(dispatch.subject, "action") else {
            throw invalid("typed dispatch must publish the selected action's State", at: machine)
        }
        let cases = dispatch.cases.compactMap { $0.as(SwitchCaseSyntax.self) }
            .filter { matches($0, action: action, parameter: parameter) }
        guard cases.count == 1, let branch = cases.first else {
            throw invalid("typed dispatch must select the authored case and argument label for '\(stepName)'", at: router)
        }
        var commit = Array(branch.statements)
        if let parameter {
            guard parameter.selectedSetup(commit.prefix(2), rejecting: .noSuccessor) else {
                throw invalid("typed dispatch must capture the selected action argument after membership", at: branch)
            }
            commit.removeFirst(2)
        }
        guard validCommit(commit, step: stepName, checking: checking, direct: directCommit, parameter: parameter) else {
            throw invalid("typed dispatch must publish the State returned by '\(stepName)'", at: router)
        }

        let visitors = functions.filter { $0.name.text == visitorName }
        guard visitors.count == 1, let visitor = visitors.first, let body = visitor.body,
              validVisitorParameters(visitor.signature.parameterClause.parameters, argument: parameter),
              validVisitor(Array(body.statements), step: stepName, checking: checking, parameter: parameter) else {
            throw invalid("typed visitor must publish the State returned by '\(stepName)'", at: machine)
        }
        try validateVisitorDispatch(functions, action: action, visitorName: visitorName, in: machine, parameter: parameter)
    }

    private static func validateVisitorDispatch(
        _ functions: [FunctionDeclSyntax], action: String, visitorName: String, in machine: StructDeclSyntax,
        parameter: FieldIdentityParameterSyntax?
    ) throws {
        let routers = functions.filter { declaration in
            let parameters = declaration.signature.parameterClause.parameters
            return declaration.name.text == "_visitSuccessors" && parameters.count == 3 && parameters.first?.firstName.text == "for"
        }
        guard routers.count == 1, let router = routers.first, router.modifiers.map(\.name.text) == ["private"],
              router.signature.parameterClause.parameters.map(\.firstName.text) == ["for", "checking", "_"],
              router.signature.parameterClause.parameters.compactMap({ $0.secondName?.text }) == ["action", "context", "visit"],
              router.signature.parameterClause.parameters.first?.type.trimmedDescription == "Action",
              let body = router.body, body.statements.count == 1,
              let dispatch = body.statements.first.flatMap(expression)?.as(SwitchExprSyntax.self),
              directName(dispatch.subject, "action") else {
            throw invalid("typed visitor must select its authored public action", at: machine)
        }
        let branches = dispatch.cases.compactMap { $0.as(SwitchCaseSyntax.self) }
            .filter { matches($0, action: action, parameter: parameter) }
        let setupCount = parameter == nil ? 0 : 2
        guard branches.count == 1, let branch = branches.first, branch.statements.count == setupCount + 1 else {
            throw invalid("typed visitor must bind its authored case and argument label", at: router)
        }
        let statements = Array(branch.statements)
        if let parameter, !parameter.selectedSetup(statements.prefix(setupCount), rejecting: .empty) {
            throw invalid("typed visitor must check membership before capturing the selected action argument", at: branch)
        }
        let labels: [String?] = parameter.map { ["from", $0.raw, "checking", nil] } ?? ["from", "checking", nil]
        guard let returned = statements.last?.item.as(ReturnStmtSyntax.self)?.expression,
              let checked = returned.as(TryExprSyntax.self), checked.questionOrExclamationMark == nil,
              let call = checked.expression.as(FunctionCallExprSyntax.self), qualified(call.calledExpression, root: "Self", member: visitorName),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty, call.arguments.map({ $0.label?.text }) == labels else {
            throw invalid("typed visitor must forward the selected action to '\(visitorName)'", at: branch)
        }
        let arguments = Array(call.arguments)
        guard directName(arguments[0].expression, "_execution"),
              let context = arguments.suffix(2).first?.expression.as(InOutExprSyntax.self),
              directName(context.expression, "context"),
              arguments.last.map({ directName($0.expression, "visit") }) == true,
              parameter.map({ directName(arguments[1].expression, $0.captured) }) ?? true else {
            throw invalid("typed visitor must forward the original snapshot, argument, checking context and callback", at: branch)
        }
    }

    private static func validCommit(
        _ body: [CodeBlockItemSyntax], step: String, checking: Bool, direct: Bool, parameter: FieldIdentityParameterSyntax?
    ) -> Bool {
        let guardIndex = (direct ? 0 : 1) + (checking ? 1 : 0)
        guard body.count == guardIndex + (direct ? 2 : 3),
              direct || typedState(body[0], from: "_execution"),
              !checking || checkingLocal(body[guardIndex - 1]),
              stepGuard(body[guardIndex], step: step, context: checking ? "_typedContext" : nil,
                  direct: direct, visitor: false, parameter: parameter),
              let output = body.last?.item.as(ReturnStmtSyntax.self)?.expression,
              output.as(BooleanLiteralExprSyntax.self)?.literal.text == "true" else { return false }
        if direct { return true }
        guard let publish = expression(body[guardIndex + 1]) else { return false }
        return commitsSnapshot(publish)
    }

    private static func validVisitorParameters(_ parameters: FunctionParameterListSyntax, argument: FieldIdentityParameterSyntax?) -> Bool {
        var values = Array(parameters)
        if let argument {
            guard values.count == 4, argument.typedParameter(values.remove(at: 1)) else { return false }
        }
        guard values.count == 3 else { return false }
        return values.map { $0.firstName.text } == ["from", "checking", "_"]
            && values.compactMap { $0.secondName?.text } == ["state", "context", "visit"]
            && values[0].type.trimmedDescription == "Snapshot"
    }

    private static func validVisitor(
        _ body: [CodeBlockItemSyntax], step: String, checking: Bool, parameter: FieldIdentityParameterSyntax?
    ) -> Bool {
        guard body.count == 5, typedState(body[0], from: "state"),
              let run = body[1].item.as(DoStmtSyntax.self), let guardStatement = run.body.statements.first,
              run.body.statements.count == 1, run.catchClauses.count == 1, let caught = run.catchClauses.first,
              caught.body.statements.count == 1, let failure = caught.body.statements.first?.item.as(ReturnStmtSyntax.self),
              let reasons = failure.expression?.as(ArrayExprSyntax.self)?.elements, reasons.count == 1,
              let reason = reasons.first?.expression, directName(reason, "failure"),
              stepGuard(guardStatement, step: step, context: checking ? "context" : nil, direct: false, visitor: true, parameter: parameter),
              publishesBranch(body[2]), let publish = expression(body[3])?.as(TryExprSyntax.self), publish.questionOrExclamationMark == nil,
              let visit = publish.expression.as(FunctionCallExprSyntax.self), directName(visit.calledExpression, "visit"),
              let argument = onlyArgument(visit, label: nil), snapshot(argument),
              let output = body[4].item.as(ReturnStmtSyntax.self)?.expression else { return false }
        return output.as(ArrayExprSyntax.self)?.elements.isEmpty == true
    }

    static func matches(_ branch: SwitchCaseSyntax, action: String, parameter: FieldIdentityParameterSyntax?) -> Bool {
        guard let label = branch.label.as(SwitchCaseLabelSyntax.self), label.caseItems.count == 1,
              let entry = label.caseItems.first, entry.whereClause == nil,
              let expression = entry.pattern.as(ExpressionPatternSyntax.self)?.expression else { return false }
        if let parameter { return parameter.matches(expression, actionName: action) }
        guard let value = expression.as(MemberAccessExprSyntax.self), value.base == nil, value.declName.argumentNames == nil else { return false }
        return value.declName.baseName.text.filter { $0 != "`" } == action.filter { $0 != "`" }
    }

    private static func binding(_ statement: CodeBlockItemSyntax, named name: String) -> PatternBindingSyntax? {
        guard let variable = statement.item.as(VariableDeclSyntax.self), variable.bindingSpecifier.text == "var",
              variable.modifiers.isEmpty, variable.bindings.count == 1, let binding = variable.bindings.first,
              binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == name, binding.accessorBlock == nil else { return nil }
        return binding
    }

    static func typedState(_ statement: CodeBlockItemSyntax, from root: String) -> Bool {
        guard let binding = binding(statement, named: "_typedState"), binding.typeAnnotation == nil,
              let source = binding.initializer?.value else { return false }
        return qualified(source, root: root, member: "state")
    }

    private static func checkingLocal(_ statement: CodeBlockItemSyntax) -> Bool {
        guard let local = binding(statement, named: "_typedContext"),
              local.initializer?.value.is(NilLiteralExprSyntax.self) == true else { return false }
        return local.typeAnnotation?.type.tokens(viewMode: .sourceAccurate).map(\.text) == ["CheckingContext", "<", "CheckingRegisters", ">", "?"]
    }

    private static func stepGuard(
        _ statement: CodeBlockItemSyntax, step: String, context: String?, direct: Bool, visitor: Bool,
        parameter: FieldIdentityParameterSyntax?
    ) -> Bool {
        guard let guardStatement = statement.item.as(GuardStmtSyntax.self), guardStatement.conditions.count == 1,
              case .expression(let condition)? = guardStatement.conditions.first?.condition,
              validStepCall(condition, step: step, context: context, direct: direct, parameter: parameter,
                  payload: visitor ? parameter?.raw : parameter?.captured),
              guardStatement.body.statements.count == 1,
              let rejection = guardStatement.body.statements.first else { return false }
        if visitor {
            return rejection.item.as(ReturnStmtSyntax.self)?.expression?.as(ArrayExprSyntax.self)?.elements.isEmpty == true
        }
        guard let failure = rejection.item.as(ThrowStmtSyntax.self) else { return false }
        return qualified(failure.expression, root: "GeneratedMachineError", member: "noMatchingSuccessor")
    }

    static func validStepCall(
        _ condition: ExprSyntax, step: String, context: String?, direct: Bool,
        parameter: FieldIdentityParameterSyntax?, payload: String?
    ) -> Bool {
        guard let checked = condition.as(TryExprSyntax.self), checked.questionOrExclamationMark == nil,
              let call = checked.expression.as(FunctionCallExprSyntax.self), qualified(call.calledExpression, root: "Self", member: step),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty, let target = call.arguments.first,
              target.label == nil, let reference = target.expression.as(InOutExprSyntax.self),
              direct ? qualified(reference.expression, root: "_execution", member: "_state") : directName(reference.expression, "_typedState")
        else { return false }
        var arguments = Array(call.arguments.dropFirst())[...]
        if let parameter {
            guard let argument = arguments.popFirst(), argument.label?.text == parameter.raw,
                  let payload, directName(argument.expression, payload) else { return false }
        }
        if let context {
            guard let argument = arguments.popFirst(), argument.label?.text == "checking",
                  let reference = argument.expression.as(InOutExprSyntax.self), directName(reference.expression, context) else { return false }
        }
        return arguments.isEmpty
    }

    static func validateSnapshotBacking(in machine: StructDeclSyntax) throws {
        let snapshots = machine.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
            .filter { $0.name.text == "Snapshot" }
        guard snapshots.count == 1, let declaration = snapshots.first else {
            throw invalid("typed dispatch requires the original Snapshot backing", at: machine)
        }
        let variables = declaration.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }
        let bindings = variables.flatMap { variable in variable.bindings.map { (variable, $0) } }
        let fields = bindings.filter { $0.1.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "_state" }
        let views = bindings.filter { $0.1.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "state" }
        let initializers = declaration.memberBlock.members.compactMap { $0.decl.as(InitializerDeclSyntax.self) }
        guard fields.count == 1, let (storage, stored) = fields.first, storage.bindingSpecifier.text == "var",
              storage.modifiers.map(\.name.text) == ["fileprivate"], stored.typeAnnotation?.type.trimmedDescription == "State",
              stored.accessorBlock == nil, stored.initializer == nil,
              views.count == 1, let (view, computed) = views.first, view.bindingSpecifier.text == "var",
              view.modifiers.map(\.name.text) == ["public"], computed.typeAnnotation?.type.trimmedDescription == "State",
              case .getter(let getter)? = computed.accessorBlock?.accessors, getter.count == 1,
              let read = getter.first.flatMap(expression), directName(read, "_state"),
              initializers.count == 1, let initializer = initializers.first,
              initializer.modifiers.map(\.name.text) == ["fileprivate"],
              let parameter = initializer.signature.parameterClause.parameters.first,
              initializer.signature.parameterClause.parameters.count == 1, parameter.firstName.text == "state",
              parameter.secondName == nil, parameter.type.trimmedDescription == "State",
              let body = initializer.body?.statements, body.count == 1, let assignment = body.first.flatMap(expression),
              assignsBacking(assignment) else { throw invalid("typed dispatch requires the original Snapshot backing", at: declaration) }
    }

    private static func assignsBacking(_ expression: ExprSyntax) -> Bool {
        if let infix = expression.as(InfixOperatorExprSyntax.self) {
            return infix.operator.is(AssignmentExprSyntax.self) && backingName(infix.leftOperand) && directName(infix.rightOperand, "state")
        }
        guard let elements = expression.as(SequenceExprSyntax.self).map({ Array($0.elements) }), elements.count == 3 else { return false }
        return backingName(elements[0]) && elements[1].is(AssignmentExprSyntax.self) && directName(elements[2], "state")
    }

    private static func backingName(_ expression: ExprSyntax) -> Bool {
        directName(expression, "_state") || qualified(expression, root: "self", member: "_state")
    }

    private static func commitsSnapshot(_ expression: ExprSyntax) -> Bool {
        if let infix = expression.as(InfixOperatorExprSyntax.self) {
            return infix.operator.is(AssignmentExprSyntax.self) && directName(infix.leftOperand, "_execution") && snapshot(infix.rightOperand)
        }
        guard let elements = expression.as(SequenceExprSyntax.self).map({ Array($0.elements) }), elements.count == 3 else { return false }
        return directName(elements[0], "_execution") && elements[1].is(AssignmentExprSyntax.self) && snapshot(elements[2])
    }

    private static func snapshot(_ expression: ExprSyntax) -> Bool {
        guard let call = expression.as(FunctionCallExprSyntax.self), directName(call.calledExpression, "Snapshot"),
              let value = onlyArgument(call, label: "state") else { return false }
        return directName(value, "_typedState")
    }

    private static func publishesBranch(_ statement: CodeBlockItemSyntax) -> Bool {
        guard let deferred = statement.item.as(DeferStmtSyntax.self), deferred.body.statements.count == 1,
              let call = deferred.body.statements.first.flatMap(expression)?.as(FunctionCallExprSyntax.self),
              libraryCall(call, named: "_nativePublishSingleBranchYield"), call.arguments.count == 2,
              let first = call.arguments.first, first.label == nil, let context = first.expression.as(InOutExprSyntax.self),
              directName(context.expression, "context"), let arm = call.arguments.last, arm.label?.text == "arm" else { return false }
        return arm.expression.is(NilLiteralExprSyntax.self)
    }

    private static func onlyArgument(_ call: FunctionCallExprSyntax, label: String?) -> ExprSyntax? {
        guard call.arguments.count == 1, let argument = call.arguments.first, argument.label?.text == label,
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
        return argument.expression
    }

    static func expression(_ item: CodeBlockItemSyntax) -> ExprSyntax? {
        item.item.as(ExprSyntax.self) ?? item.item.as(ExpressionStmtSyntax.self)?.expression
    }
}
