import SwiftSyntax
import SwiftTLA

extension ProcessTransitionValidation {
    static func validateRoutes(
        _ functions: [FunctionDeclSyntax], machine: StructDeclSyntax, edges: [ActionID: NativeProcessTransitionPlan.Edge],
        compilation: MacroCompilation, slots: [VariableID: String], counter: String
    ) throws {
        try validateSend(functions, machine: machine)
        let commit = try router("_commitSelected", parameters: ["_"], functions: functions, machine: machine)
        let visitor = try router("_visitSuccessors", parameters: ["for", "checking", "_"], functions: functions, machine: machine)
        for (action, edge) in edges.sorted(by: { $0.key.ordinal < $1.key.ordinal }) {
            let suffix = String(action.ordinal)
            let prepare = try function("_prepareTurn" + suffix, in: functions, at: machine)
            let step = try function("_step" + suffix, in: functions, at: machine)
            try validatePrepare(prepare, step: step, edge: edge, action: action, counter: counter,
                variables: compilation.api.variables, slots: slots)
            guard let registered = compilation.api.actions.first(where: { $0.compiledAction == action }) else {
                throw invalid("the permitted edge has no generated public action", at: machine)
            }
            let commitCase = try actionCase(registered.swiftIdentifier, in: commit)
            try validateCommit(commitCase, action: action)
            let visitorCase = try actionCase(registered.swiftIdentifier, in: visitor)
            let visitorName = "_visitSuccessors" + suffix
            try validateVisitorRoute(visitorCase, destination: visitorName)
            try validateVisitor(try function(visitorName, in: functions, at: machine), action: action, edge: edge)
        }
    }

    private static func validateSend(_ functions: [FunctionDeclSyntax], machine: StructDeclSyntax) throws {
        let candidates = functions.filter { declaration in
            let parameters = declaration.signature.parameterClause.parameters
            return declaration.name.text == "send" && declaration.genericParameterClause == nil
                && declaration.signature.effectSpecifiers?.asyncSpecifier == nil && declaration.signature.returnClause == nil
                && parameters.count == 1 && parameters.first?.type.as(IdentifierTypeSyntax.self)?.name.text == "Action"
        }
        let freshness = machine.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }.filter { variable in
            variable.bindings.contains { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "_processFreshness" }
        }
        guard freshness.count == 1, let declaration = freshness.first,
              declaration.modifiers.map(\.name.text) == ["private"], declaration.attributes.isEmpty,
              declaration.bindingSpecifier.text == "var", declaration.bindings.count == 1, let field = declaration.bindings.first,
              field.typeAnnotation == nil, field.accessorBlock == nil,
              let initial = field.initializer?.value, call(initial, named: "_NativeProcessFreshness", labels: [], root: "SwiftTLA") != nil else {
            throw invalid("the live machine must own its version token independently of the snapshot", at: machine)
        }
        guard candidates.count == 1, let send = candidates.first, send.modifiers.map(\.name.text) == ["public", "mutating"],
              tokens(send.signature) == ["(", "_", "action", ":", "Action", ")", "throws"],
              let body = send.body?.statements, body.count == 2,
              let route = body.first.flatMap(FieldIdentityProjection.expression)?.as(IfExprSyntax.self), route.elseBody == nil,
              route.conditions.count == 1, case .expression(let condition)? = route.conditions.first?.condition,
              tokens(condition) == ["try", "!", "_commitSelected", "(", "action", ")"],
              route.body.statements.count == 1, let fallback = route.body.statements.first.flatMap(FieldIdentityProjection.expression),
              tokens(fallback) == ["try", "_applySelected", "(", "action", ")"],
              let publication = body.last.flatMap(FieldIdentityProjection.expression),
              let assignment = assignment(publication), FieldIdentityProjection.directName(assignment.0, "_processFreshness"),
              call(assignment.1, named: "_NativeProcessFreshness", labels: [], root: "SwiftTLA") != nil else {
            throw invalid("public send must dispatch its original action and replace freshness only after normal completion", at: machine)
        }
    }

    private static func validateCommit(_ branch: SwitchCaseSyntax, action: ActionID) throws {
        let statements = Array(branch.statements)
        let contextType = ["CheckingContext", "<", "CheckingRegisters", ">", "?"]
        guard statements.count == 4, nilLocal(statements[0], name: "context", type: contextType),
              nilLocal(statements[1], name: "arm", type: nativeIntTypeTokens + ["?"]),
              let prepared = localBinding(statements[2], name: "prepared"), prepared.typeAnnotation == nil,
              let initializer = prepared.initializer?.value,
              validPrepareCall(initializer, action: action, snapshot: "_execution", freshness: "_processFreshness") else {
            throw invalid("the selected action must prepare from the live snapshot and version", at: branch)
        }
        let (disabled, completed) = try preparationCases(statements[3])
        guard disabled.statements.count == 1, let rejection = disabled.statements.first?.item.as(ThrowStmtSyntax.self),
              FieldIdentityProjection.qualified(rejection.expression, root: "GeneratedMachineError", member: "noMatchingSuccessor"),
              completed.statements.count == 2,
              let publication = completed.statements.first.flatMap(FieldIdentityProjection.expression),
              let store = assignment(publication), FieldIdentityProjection.directName(store.0, "_execution"),
              validSuccessorCall(store.1, snapshot: "_execution", freshness: "_processFreshness"),
              completed.statements.last?.item.as(ReturnStmtSyntax.self)?.expression.map(tokens) == ["true"] else {
            throw invalid("commit must publish only the consumed transition on its original live version", at: branch)
        }
    }

    private static func validateVisitorRoute(_ branch: SwitchCaseSyntax, destination: String) throws {
        guard branch.statements.count == 1, let returned = branch.statements.first?.item.as(ReturnStmtSyntax.self)?.expression,
              let attempt = checked(returned),
              let invocation = call(attempt, named: destination, labels: ["from", "checking", nil], root: "Self"),
              invocation.arguments.map({ tokens($0.expression) }) == [["_execution"], ["&", "context"], ["visit"]] else {
            throw invalid("the selected process action must forward to its own visitor", at: branch)
        }
    }

    private static func validateVisitor(_ visitor: FunctionDeclSyntax, action: ActionID, edge: NativeProcessTransitionPlan.Edge) throws {
        guard visitor.modifiers.map(\.name.text) == ["private", "static"], let body = visitor.body, body.statements.count == 5 else {
            throw invalid("the visitor must consume the prepared transition for this action", at: visitor)
        }
        let statements = Array(body.statements)
        guard let fresh = localBinding(statements[0], name: "freshness"), fresh.typeAnnotation == nil,
              let value = fresh.initializer?.value, call(value, named: "_NativeProcessFreshness", labels: [], root: "SwiftTLA") != nil,
              nilLocal(statements[1], name: "arm", type: nativeIntTypeTokens + ["?"]),
              let prepared = localBinding(statements[2], name: "prepared"), prepared.initializer == nil,
              prepared.typeAnnotation.map({ tokens($0.type) }) == prepareType(edge),
              let run = statements[3].item.as(DoStmtSyntax.self), run.body.statements.count == 1,
              let evaluation = run.body.statements.first.flatMap(FieldIdentityProjection.expression),
              let store = assignment(evaluation), FieldIdentityProjection.directName(store.0, "prepared"),
              validPrepareCall(store.1, action: action, snapshot: "state", freshness: "freshness"),
              run.catchClauses.count == 1, let failure = run.catchClauses.first, preservesFailure(failure) else {
            throw invalid("the visitor must prepare its own action and retain a reached evaluation failure", at: visitor)
        }
        let (disabled, completed) = try preparationCases(statements[4])
        guard disabled.statements.count == 1, isEmptyReturn(disabled.statements.first),
              completed.statements.count == 4, let local = completed.statements.first, let next = localBinding(local, name: "successor"),
              next.typeAnnotation == nil, let initializer = next.initializer?.value,
              validSuccessorCall(initializer, snapshot: "state", freshness: "freshness") else {
            throw invalid("the visitor must compute its successor by consuming the prepared edge", at: visitor)
        }
        let publication = Array(completed.statements)
        guard let deferred = publication[1].item.as(DeferStmtSyntax.self), deferred.body.statements.count == 1,
              let record = deferred.body.statements.first.flatMap(FieldIdentityProjection.expression),
              let yield = call(record, named: "_nativePublishSingleBranchYield", labels: [nil, "arm"], root: "SwiftTLA"),
              yield.arguments.map({ tokens($0.expression) }) == [["&", "context"], ["arm"]],
              let visiting = FieldIdentityProjection.expression(publication[2]), let attempt = checked(visiting),
              let callback = call(attempt, named: "visit", labels: [nil]),
              callback.arguments.first.map({ FieldIdentityProjection.directName($0.expression, "successor") }) == true,
              isEmptyReturn(publication.last) else {
            throw invalid("the visitor must publish the consumed successor and its existing branch evidence", at: visitor)
        }
    }

    private static func validPrepareCall(_ source: ExprSyntax, action: ActionID, snapshot: String, freshness: String) -> Bool {
        guard let attempt = checked(source),
              let prepare = call(attempt, named: "_prepareTurn\(action.ordinal)",
                  labels: ["from", "freshness", "checking", "entering"], root: "Self") else { return false }
        return prepare.arguments.map { tokens($0.expression) } == [[snapshot], [freshness], ["&", "context"], ["&", "arm"]]
    }

    private static func validSuccessorCall(_ source: ExprSyntax, snapshot: String, freshness: String) -> Bool {
        guard let attempt = checked(source),
              let successor = call(attempt, named: "successor", labels: ["from", "freshness"], root: "turn") else { return false }
        return successor.arguments.map { tokens($0.expression) } == [[snapshot], [freshness]]
    }

    private static func preservesFailure(_ failure: CatchClauseSyntax) -> Bool {
        let catchTokens = ["let", "failure", "as", "NativeMachineEvaluationError", "where",
            "SwiftTLA", ".", "_nativeIsModelEvaluationFailure", "(", "failure", ")"]
        guard failure.catchItems.map(tokens) == [catchTokens], failure.body.statements.count == 1,
              let returned = failure.body.statements.first?.item.as(ReturnStmtSyntax.self)?.expression,
              let reasons = returned.as(ArrayExprSyntax.self), reasons.elements.count == 1,
              let reason = reasons.elements.first?.expression else { return false }
        return FieldIdentityProjection.directName(reason, "failure")
    }

    private static func nilLocal(_ statement: CodeBlockItemSyntax, name: String, type: [String]) -> Bool {
        guard let local = localBinding(statement, name: name, specifier: "var"),
              local.typeAnnotation.map({ tokens($0.type) }) == type else { return false }
        return local.initializer?.value.is(NilLiteralExprSyntax.self) == true
    }

    private static func preparationCases(_ statement: CodeBlockItemSyntax) throws -> (SwitchCaseSyntax, SwitchCaseSyntax) {
        guard let branch = FieldIdentityProjection.expression(statement)?.as(SwitchExprSyntax.self),
              tokens(branch.subject) == ["consume", "prepared"], branch.cases.count == 2,
              let disabled = branch.cases.first?.as(SwitchCaseSyntax.self), tokens(disabled.label) == ["case", ".", "disabled", ":"],
              let completed = branch.cases.last?.as(SwitchCaseSyntax.self),
              tokens(completed.label) == ["case", ".", "completed", "(", "let", "turn", ")", ":"] else {
            throw invalid("the selected route must consume its own prepared outcome", at: statement)
        }
        return (disabled, completed)
    }

    private static func router(
        _ name: String, parameters: [String], functions: [FunctionDeclSyntax], machine: StructDeclSyntax
    ) throws -> SwitchExprSyntax {
        let candidates = functions.filter {
            $0.name.text == name && $0.signature.parameterClause.parameters.map(\.firstName.text) == parameters
        }
        guard candidates.count == 1, let router = candidates.first, let body = router.body?.statements, body.count == 1,
              let branch = body.first.flatMap(FieldIdentityProjection.expression)?.as(SwitchExprSyntax.self),
              FieldIdentityProjection.directName(branch.subject, "action") else {
            throw invalid("expected the original process action dispatch through '\(name)'", at: machine)
        }
        return branch
    }

    private static func actionCase(_ name: String, in dispatch: SwitchExprSyntax) throws -> SwitchCaseSyntax {
        let cases = dispatch.cases.compactMap { $0.as(SwitchCaseSyntax.self) }
            .filter { FieldIdentityProjection.matches($0, action: name, parameter: nil) }
        guard cases.count == 1, let selected = cases.first else {
            throw invalid("missing dispatch case for the authored action '\(name)'", at: dispatch)
        }
        return selected
    }

    private static func function(_ name: String, in functions: [FunctionDeclSyntax], at machine: StructDeclSyntax) throws -> FunctionDeclSyntax {
        let candidates = functions.filter { $0.name.text == name }
        guard candidates.count == 1, let selected = candidates.first else { throw invalid("missing generated '\(name)'", at: machine) }
        return selected
    }

    private static func assignment(_ expression: ExprSyntax) -> (ExprSyntax, ExprSyntax)? {
        if let infix = expression.as(InfixOperatorExprSyntax.self), infix.operator.is(AssignmentExprSyntax.self) {
            return (infix.leftOperand, infix.rightOperand)
        }
        guard let sequence = expression.as(SequenceExprSyntax.self), sequence.elements.count == 3 else { return nil }
        let parts = Array(sequence.elements)
        return parts[1].is(AssignmentExprSyntax.self) ? (parts[0], parts[2]) : nil
    }

    private static func checked(_ expression: ExprSyntax) -> ExprSyntax? {
        guard let attempt = expression.as(TryExprSyntax.self), attempt.questionOrExclamationMark == nil else { return nil }
        return attempt.expression
    }

    private static func isEmptyReturn(_ statement: CodeBlockItemSyntax?) -> Bool {
        statement?.item.as(ReturnStmtSyntax.self)?.expression?.as(ArrayExprSyntax.self)?.elements.isEmpty == true
    }
}
