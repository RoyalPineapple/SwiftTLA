import SwiftParser
import SwiftSyntax
import SwiftTLA

private let nativeBoolType = "SwiftTLA.TLAValue.BooleanLiteralType"

package func verifyGeneratedPublicSendOutput(_ declarations: [DeclSyntax]) throws {
    func tokens(_ source: String) -> [String] {
        Parser.parse(source: source).tokens(viewMode: .sourceAccurate)
            .filter { $0.tokenKind != .endOfFile }.map(\.text)
    }
    func invalid(_ path: String, _ expected: String) -> CompilationDiagnostic {
        CompilationDiagnostic(
            code: .unsupportedGeneratedValueShape, stage: .validation, path: path,
            expected: expected, actual: "the emitted action route or label differs",
            nextSafeAction: "Report this native action routing failure."
        )
    }
    let methods = declarations.compactMap { $0.as(FunctionDeclSyntax.self) }
    let successorWrappers = methods.filter {
        $0.name.text == "_successors"
            && $0.signature.parameterClause.parameters.first?.firstName.text == "for"
    }
    let expectedSuccessorWrappers = [
        """
        private func _successors(for action: Action) throws -> [Snapshot] {
            var context: CheckingContext<CheckingRegisters>?
            return try _successors(for: action, checking: &context)
        }
        """,
        """
        private func _successors(for action: Action, checking context: inout CheckingContext<CheckingRegisters>?) throws -> [Snapshot] {
            var result: [Snapshot] = []
            let failures = try _visitSuccessors(for: action, checking: &context) { SwiftTLA._appendNativeOutcome(&result, $0) }
            if let failure = SwiftTLA._firstNativeEvaluationFailure(failures) { throw failure }
            return result
        }
        """,
    ]
    guard successorWrappers.count == expectedSuccessorWrappers.count,
          expectedSuccessorWrappers.allSatisfy({ expected in
              successorWrappers.filter {
                  Array($0.tokens(viewMode: .sourceAccurate)).map(\.text) == tokens(expected)
              }.count == 1
          }) else {
        throw invalid("native.action.successorRoute", "both wrappers preserve the complete successor list")
    }
    let collectors = methods.filter { $0.name.text == "_sendOutcome" }
    guard collectors.count == 1,
          Array(collectors[0].tokens(viewMode: .sourceAccurate)).map(\.text) == tokens("""
        private func _sendOutcome(for action: Action) throws -> SwiftTLA._NativeSendOutcome<Snapshot> {
            var context: CheckingContext<CheckingRegisters>?
            return try SwiftTLA._NativeSendOutcome<Snapshot>.collect { visit in
                try _visitSuccessors(for: action, checking: &context, visit)
            }
        }
        """) else {
        throw invalid("native.action.sendCollector", "retain only the first candidate and drain failures before selection")
    }
    let enabled = methods.filter { $0.name.text == "isEnabled" }
    guard enabled.count == 1, Array(enabled[0].tokens(viewMode: .sourceAccurate)).map(\.text) == tokens("""
        public func isEnabled(_ action: Action) throws -> \(nativeBoolType) {
            try _sendOutcome(for: action).isEnabled
        }
        """) else { throw invalid("native.action.enabled", "drain the same action outcomes as send") }
    let send = methods.filter { $0.name.text == "_applySelected" }
    let expectedSend = tokens("""
        private mutating func _applySelected(_ action: Action) throws {
            let next = try _sendOutcome(for: action).selected(missing: .noMatchingSuccessor, ambiguous: .ambiguousAction)
            _execution = next
        }
        """)
    guard send.count == 1,
          Array(send[0].tokens(viewMode: .sourceAccurate)).map(\.text) == expectedSend else {
        throw invalid("native.action.send", "the public send applies exactly one selected successor")
    }
}

package func verifyGeneratedValidationDelegationOutput(_ declaration: DeclSyntax?) throws {
    let expected = Parser.parse(source: """
    public func visitValidationOutcomes(checking context: inout CheckingContext<CheckingRegisters>,
                                        _ visit: (Action, Self) throws -> \(nativeBoolType),
                                        onEvaluationFailure: (Action, NativeMachineEvaluationError) throws -> \(nativeBoolType)) throws -> \(nativeBoolType) {
        var run: CheckingContext<CheckingRegisters>? = context
        defer { context = run! }
        return try _visitSuccessors(checking: &run, visit, onEvaluationFailure: onEvaluationFailure)
    }
    """).statements.first?.item.as(FunctionDeclSyntax.self)
    guard let actual = declaration?.as(FunctionDeclSyntax.self), let expected,
          Array(actual.tokens(viewMode: .sourceAccurate)).map(\.text)
            == Array(expected.tokens(viewMode: .sourceAccurate)).map(\.text) else {
        throw CompilationDiagnostic(
            code: .unsupportedGeneratedValueShape, stage: .validation,
            path: "native.validation.delegation",
            expected: "forward every successor and exact action failure through the generated checking entry point",
            actual: "the emitted validation entry point differs from the checked rule",
            nextSafeAction: "Report this native validation generation failure."
        )
    }
}

package func verifyGeneratedSuccessorOutput(
    _ declaration: DeclSyntax?, body: CompiledActionExpr, actionID: Int, parameters: String, arguments: String,
    configurationParameters: String, configurationArguments: String, usesCollectionCommit: Bool = false, recordsBranchOrigins: Bool = false,
    validatesStateStorage: Bool = false
) throws {
    guard matchesGeneratedSuccessorOutput(declaration, single: body.emitsAtMostOneCandidate, actionID: actionID,
        parameters: parameters, arguments: arguments, configurationParameters: configurationParameters,
        configurationArguments: configurationArguments, usesCollectionCommit: usesCollectionCommit,
        recordsBranchOrigins: recordsBranchOrigins, validatesStateStorage: validatesStateStorage) else {
        throw invalidGeneratedSuccessor(actionID)
    }
}

package struct CapturedSuccessorDelivery: Sendable {
    package enum Mode: String, Sendable {
        case single
        case deduplicating
    }

    package let mode: Mode
    package let candidate: [String]
    package let binding: String
    package let tested: [String]
    package let stored: [String]
    package let visited: [String]
    package let origin: [String]
}

package func verifyCapturedScalarSendVisitor(_ declaration: DeclSyntax, actionID: Int) throws -> CapturedSuccessorDelivery {
    for single in [true, false] {
        for recordsBranchOrigins in [true, false] {
            if matchesGeneratedSuccessorOutput(declaration, single: single, actionID: actionID,
                parameters: "", arguments: "", configurationParameters: "", configurationArguments: "",
                usesCollectionCommit: false, recordsBranchOrigins: recordsBranchOrigins),
                let callback = capturedSuccessorDelivery(declaration, single: single) {
                return callback
            }
        }
    }
    throw invalidGeneratedSuccessor(actionID)
}

// The exact token match has already established the branch, order and primitive calls.
// Recover their operands from that very closure rather than returning template names.
private func capturedSuccessorDelivery(_ declaration: DeclSyntax, single: Bool) -> CapturedSuccessorDelivery? {
    func call(_ expression: ExprSyntax?) -> FunctionCallExprSyntax? {
        let operand = expression?.as(TryExprSyntax.self)?.expression ?? expression
        return operand?.as(FunctionCallExprSyntax.self)
    }
    func expression(_ item: CodeBlockItemSyntax?) -> ExprSyntax? {
        item?.item.as(ExprSyntax.self) ?? item?.item.as(ExpressionStmtSyntax.self)?.expression
    }
    func local(_ item: CodeBlockItemSyntax?) -> PatternBindingSyntax? {
        item?.item.as(VariableDeclSyntax.self)?.bindings.first
    }
    func words(_ expression: ExprSyntax) -> [String] {
        expression.tokens(viewMode: .sourceAccurate).map(\.text)
    }

    guard let returned = declaration.as(FunctionDeclSyntax.self)?.body?.statements.last?.item.as(ReturnStmtSyntax.self),
          let callback = call(returned.expression)?.trailingClosure else { return nil }
    let body = Array(callback.statements)
    guard body.count == (single ? 2 : 4),
          let report = call(expression(body[single ? 0 : 2]))?.arguments.first?.expression,
          let origin = call(report)?.arguments.first?.expression else { return nil }

    if single {
        guard let candidate = call(expression(body[1]))?.arguments.first?.expression else { return nil }
        return .init(mode: .single, candidate: words(candidate), binding: "",
            tested: [], stored: [], visited: words(candidate), origin: words(origin))
    }

    guard let declaration = local(body[0]),
          let binding = declaration.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
          let candidate = declaration.initializer?.value,
          let test = local(body[1])?.initializer?.value.as(PrefixOperatorExprSyntax.self)?.expression,
          let tested = call(test)?.arguments.first?.expression,
          let accepted = expression(body[3])?.as(IfExprSyntax.self)?.body.statements,
          let stored = call(expression(accepted.first))?.arguments.first?.expression,
          let visited = call(expression(accepted.last))?.arguments.first?.expression else { return nil }
    return .init(mode: .deduplicating, candidate: words(candidate), binding: binding,
        tested: words(tested), stored: words(stored), visited: words(visited), origin: words(origin))
}

private func matchesGeneratedSuccessorOutput(
    _ declaration: DeclSyntax?, single: Bool, actionID: Int, parameters: String, arguments: String,
    configurationParameters: String, configurationArguments: String, usesCollectionCommit: Bool,
    recordsBranchOrigins: Bool, validatesStateStorage: Bool = false
) -> Bool {
    let origin = recordsBranchOrigins ? "updates.arm" : "nil"
    let recordSingle = "yields?.append(.init(arm: \(origin), retained: true))"
    let callback = single ? recordSingle + "\ntry visit(updates.applying(to: state))" : """
    let candidate = \(validatesStateStorage ? "try " : "")updates.applying(to: state)
    let retained = !emitted.contains(candidate)
    yields?.append(.init(arm: \(origin), retained: retained))
    if retained {
        emitted.append(candidate)
        try visit(candidate)
    }
    """
    let body = usesCollectionCommit ? """
    var candidate = state
    do {
        guard try Self._commit\(actionID)(&candidate\(configurationArguments)) else { return [] }
    } catch let failure as NativeMachineEvaluationError where failure.isModelEvaluationFailure {
        return [failure]
    }
    defer {
        if context?._recordsBranchYields == true { context?._appendBranchYields([.init(arm: nil, retained: true)]) }
    }
    try visit(candidate)
    return []
    """ : """
    \(single ? "" : "var emitted: [Snapshot] = []")
    var yields: [SwiftTLA.NativeBranchYield]? = context?._recordsBranchYields == true ? [] : nil
    defer { if let yields { context?._appendBranchYields(yields) } }
    return try _visitUpdates\(actionID)(from: state\(arguments.isEmpty ? "" : ", " + arguments)\(configurationArguments), checking: &context) { updates in
        \(callback)
    }
    """
    let expected = Parser.parse(source: """
    private static func _visitSuccessors\(actionID)(from state: Snapshot\(parameters.isEmpty ? "" : ", " + parameters)\(configurationParameters), checking context: inout CheckingContext<CheckingRegisters>?,
                                                  _ visit: (Snapshot) throws -> Void) throws -> [NativeMachineEvaluationError] {
        \(body)
    }
    """).statements.first?.item.as(FunctionDeclSyntax.self)
    guard let actual = declaration?.as(FunctionDeclSyntax.self), let expected else { return false }
    return Array(actual.tokens(viewMode: .sourceAccurate)).map(\.text)
        == Array(expected.tokens(viewMode: .sourceAccurate)).map(\.text)
}

private func invalidGeneratedSuccessor(_ actionID: Int) -> CompilationDiagnostic {
    CompilationDiagnostic(
        code: .unsupportedGeneratedValueShape, stage: .validation,
        path: "native.action.successor.\(actionID)",
        expected: "apply every complete compiled update and visit each resulting snapshot once",
        actual: "the emitted successor wrapper differs from the checked rule",
        nextSafeAction: "Report this native successor generation failure."
    )
}

package func nativeOrderedIntAssignmentFailureSource(actionOrdinal: Int, preceding: [String]) -> String {
    "SwiftTLA._recordNativeOrderedIntAssignmentFailure(&context, actionOrdinal: \(actionOrdinal), "
        + "assignmentOrdinal: \(preceding.count + 1), preceding: [\(preceding.joined(separator: ", "))], reason: failure)"
}

private func nativeAlternativeFailureRecordingSource(regions: [AlternativeFailureRegion], site: BinderID,
    action: Int, lexical: [String], program: CompiledProgram) -> String? {
    func recording(in region: AlternativeFailureRegion, at position: Int, prefix: String) -> String? {
        guard lexical.count == position else { return nil }
        let before = zip(region.bindings.prefix(position), lexical).compactMap { origin, local -> String? in
            guard let name = program.binderNames[origin.binder], "_\(name)_\(origin.binder.ordinal)" == local else {
                return nil
            }
            let value: String
            switch program.bindingTypes[origin.binder] {
            case .int?: value = ".int(\(local))"
            case .bool?: value = ".bool(\(local))"
            default: return nil
            }
            return "(binding: \(origin.binder.ordinal), target: \(origin.target.ordinal), value: \(value))"
        }
        guard before.count == position else { return nil }
        return prefix + "site: \(site.ordinal), target: \(region.bindings[position].target.ordinal), "
            + "before: [\(before.joined(separator: ", "))], reason: failure)"
    }
    if let region = regions.first(where: { $0.sharedIndex(of: site) != nil }),
       let position = region.sharedIndex(of: site) {
        return recording(in: region, at: position,
            prefix: "SwiftTLA._recordNativeSharedPrefixFailure(&context, action: \(action), ")
    }
    for region in regions {
        guard let position = region.index(of: site) else { continue }
        return recording(in: region, at: position,
            prefix: "SwiftTLA._recordNativeAlternativeFailure(&context, action: \(action), branch: \(region.armOrdinal), ")
    }
    return nil
}

package func nativeActionFailureRecordingSource(value: CompiledExpression, site: BinderID, action: ActionID,
    lexical: [String], regions: [AlternativeFailureRegion], program: CompiledProgram,
    projectedPreceding: [String]? = nil) -> String? {
    let addition = value.operation == .add && value.resultType == .int
    if addition || value.isObservedAlternativeIntegerOperation,
       let branch = nativeAlternativeFailureRecordingSource(regions: regions, site: site,
           action: action.ordinal, lexical: lexical, program: program) {
        return branch
    }
    guard addition, program.requiresOrderedIntOutput(action) || projectedPreceding != nil else { return nil }
    return nativeOrderedIntAssignmentFailureSource(actionOrdinal: action.ordinal, preceding: projectedPreceding ?? lexical)
}

/// Check the two call boundaries of the prepare/install rule independently of the RHS renderer.
package typealias NativeCollectionPreparation = [(path: String, tokens: [String])]
package typealias NativeCollectionCommit = (target: VariableID, operation: CompiledOperation, preparation: NativeCollectionPreparation)
package typealias NativeCollectionCommitRoute = (name: String, action: CompiledAction, mutation: NativeCollectionCommit, helper: DeclSyntax)

package func verifyGeneratedCommitOutput(_ entry: DeclSyntax, routes: [NativeCollectionCommitRoute],
    configurationArguments: String,
    publicFields: [(id: VariableID, label: String, field: String)],
    hiddenSlots: [(id: VariableID, slot: String)]) throws {
    func words(_ text: String) -> [String] {
        Parser.parse(source: text).tokens(viewMode: .sourceAccurate).filter { $0.tokenKind != .endOfFile }.map(\.text)
    }
    func tokens<Node: SyntaxProtocol>(_ node: Node) -> [String] {
        node.tokens(viewMode: .sourceAccurate).map(\.text)
    }
    func mismatch() -> CompilationDiagnostic {
        CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
            path: "native.action.commit", expected: "prepare before installation or delegate to send",
            actual: "generated commit route differs", nextSafeAction: "Report this native commit generation failure.")
    }
    let arms = routes.map { route in
        """
        if case .\(route.name) = action {
            guard try Self._commit\(route.action.id.ordinal)(&_execution\(configurationArguments)) else {
                throw GeneratedMachineError.noMatchingSuccessor
            }
            return
        }
        """
    }
    guard tokens(entry) == words("public mutating func send(_ action: Action) throws { " +
            arms.joined(separator: "\n") + "\ntry _applySelected(action) }"),
          routes.allSatisfy({ $0.action.bindings.isEmpty && $0.action.body.emitsAtMostOneCandidate }) else {
        throw mismatch()
    }
    for route in routes {
        guard let method = route.helper.as(FunctionDeclSyntax.self), method.name.text == "_commit\(route.action.id.ordinal)",
              let items = method.body?.statements.map({ $0 }), items.count == 5,
              let prepare = items[0].item.as(FunctionDeclSyntax.self), prepare.name.text == "prepare",
              tokens(prepare.signature.parameterClause) == words("(_ state: Snapshot)"),
              let install = items[1].item.as(FunctionDeclSyntax.self), install.name.text == "install",
              install.signature.effectSpecifiers == nil,
              let destination = install.signature.parameterClause.parameters.last, tokens(destination) == words("into state: inout Snapshot"),
              tokens(items[2]) == words("guard let prepared = try prepare(state) else { return false }"),
              tokens(items[3]) == words("install(prepared, into: &state)"),
              tokens(items[4]) == words("return true"),
              let preparationBody = prepare.body,
              let prepared = preparationBody.statements.last?.item.as(ReturnStmtSyntax.self)?.expression,
              let installation = install.body?.statements.map({ $0 }), installation.count == 5,
              tokens(installation[0]) == words("let \(prepared.trimmedDescription) = prepared")
        else { throw mismatch() }

        let actual = Array(preparationBody.statements.dropLast())
        for (index, expected) in route.mutation.preparation.enumerated() {
            guard actual.indices.contains(index), tokens(actual[index]) == expected.tokens else {
                throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                    path: expected.path, expected: expected.tokens.joined(separator: " "),
                    actual: actual.indices.contains(index) ? actual[index].trimmedDescription : "missing statement",
                    nextSafeAction: "Report this native commit generation failure.")
            }
        }
        guard actual.count == route.mutation.preparation.count else { throw mismatch() }

        let empty: String
        let update: String
        switch route.mutation.operation {
        case .tupleAppend:
            empty = "[]"
            update = "_buffer.append(_element)"
        case .except:
            empty = "[:]"
            update = "if _buffer[_key] != nil { _buffer[_key] = _element }"
        default: throw mismatch()
        }
        let fields = publicFields.map { ($0.id, "state.state.\($0.field)") }
            + hiddenSlots.map { ($0.id, "state.\($0.slot)") }
        guard let original = fields.first(where: { $0.0 == route.mutation.target })?.1 else { throw mismatch() }
        var writes: [VariableID: CompiledExpression] = [:]
        var definitions: [BinderID: CompiledExpression] = [:]
        var pending = [route.action.body]
        while let part = pending.popLast() {
            switch part {
            case .assign(let id, let value):
                guard writes.updateValue(value, forKey: id) == nil else { throw mismatch() }
            case .and(let first, let second): pending.append(contentsOf: [first, second])
            case .define(let id, let value, let body):
                definitions[id] = value
                pending.append(body)
            case .guard_, .unchanged: break
            default: throw mismatch()
            }
        }
        guard var targetValue = writes[route.mutation.target] else { throw mismatch() }
        if case .boundValue(let binder) = targetValue.operation {
            guard let definition = definitions[binder] else { throw mismatch() }
            targetValue = definition
        }
        guard targetValue.operation == route.mutation.operation,
              targetValue.children.first?.operation == .stateVariable(route.mutation.target)
        else { throw mismatch() }
        func snapshotExpression(installing: Bool) -> String {
            func expression(_ id: VariableID, original: String) -> String {
                if id == route.mutation.target { return installing ? "_buffer" : empty }
                if installing, let rhs = writes[id], rhs.operation != .stateVariable(id) { return "_staged\(id.ordinal)" }
                return original
            }
            let state = publicFields.map { field in
                "\(field.label): \(expression(field.id, original: "state.state." + field.field))"
            }.joined(separator: ", ")
            let hidden = hiddenSlots.map { field in
                ", \(field.slot): \(expression(field.id, original: "state." + field.slot))"
            }.joined()
            return "Snapshot(state: State(\(state))\(hidden))"
        }
        guard tokens(installation[1]) == words("var _buffer = \(original)"),
              tokens(installation[2]) == words("state = \(snapshotExpression(installing: false))"),
              tokens(installation[3]) == words(update),
              tokens(installation[4]) == words("state = \(snapshotExpression(installing: true))")
        else { throw mismatch() }
    }
}
