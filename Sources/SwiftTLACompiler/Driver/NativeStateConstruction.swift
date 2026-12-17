import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

/// Verify the inputs to the actual initial and general successor constructors against the resolved storage layout.
enum NativeStateConstruction {
    private struct Field {
        let label: String
        let slot: String
        let projects: Bool
        let checksOffsets: Bool
    }

    static func validate(_ members: [DeclSyntax], using emitter: SwiftEmitter) throws {
        guard let source = members.first else {
            throw SourceParseDiagnostic(message: "Invalid generated State construction: missing machine members.", source: "")
        }
        let layout = emitter.model.program.layout
        let slots = nativeVariableSlots(layout)
        let fields = emitter.model.api.variables.map { field in
            Field(label: field.argumentLabel, slot: slots[field.id]!,
                projects: emitter.needsStateProjection(field.id), checksOffsets: emitter.zeroBasedStateFields.contains(field.id))
        }
        let hidden = layout.variables.filter { !$0.exposesPublicState }.map { slots[$0.id]! }
        let structs = members.compactMap { $0.as(StructDeclSyntax.self) }
        let updates = structs.filter { $0.name.text == "_Updates" }
        guard updates.count == (emitter.needsUpdateType ? 1 : 0) else {
            throw invalid("expected one update type when a step collects updates, and none otherwise", at: source)
        }
        if let update = updates.first { try validateUpdate(update, fields: fields, hidden: hidden) }

        guard let initial = method(named: "_initialStates", in: members), let initialBody = initial.body else {
            throw invalid("expected the initial outcome constructor", at: source)
        }
        let sites = NativeInitialPublication(viewMode: .sourceAccurate)
        sites.walk(initialBody)
        let selection = emitter.model.program.behavior.initialInvariant.map { "_invariant\($0.ordinal)" }
        guard let published = sites.snapshot(selection: selection) else {
            throw invalid("expected one Snapshot published as the initial result", at: initial)
        }
        try validateInitial(published, fields: fields, hidden: hidden)
    }

    private static func validateUpdate(_ update: StructDeclSyntax, fields: [Field], hidden: [String]) throws {
        guard let applying = method(named: "applying", in: update.memberBlock.members.map(\.decl)),
              let body = applying.body, body.statements.count == 1,
              let snapshot = body.statements.first.flatMap(FieldIdentityProjection.expression) else {
            throw invalid("expected the direct successor constructor", at: update)
        }
        let parameter = applying.signature.parameterClause.parameters
        guard parameter.count == 1, parameter.first?.firstName.text == "to", parameter.first?.secondName?.text == "state",
              parameter.first?.type.as(IdentifierTypeSyntax.self)?.name.text == "Snapshot" else {
            throw invalid("expected the original Snapshot for successor construction", at: applying)
        }
        try validateSuccessor(snapshot, fields: fields, hidden: hidden)
    }

    private static func method(named name: String, in declarations: [DeclSyntax]) -> FunctionDeclSyntax? {
        let matches = declarations.compactMap { $0.as(FunctionDeclSyntax.self) }.filter { $0.name.text == name }
        return matches.count == 1 ? matches.first : nil
    }

    private static func constructor(
        _ expression: ExprSyntax, fields: [Field], hidden: [String]
    ) throws -> (publicValues: LabeledExprListSyntax, hiddenValues: [LabeledExprSyntax]) {
        guard let snapshot = call(expression, named: "Snapshot"),
              snapshot.arguments.map({ $0.label?.text }) == ["state"] + hidden,
              let root = snapshot.arguments.first, let state = call(root.expression, named: "State") else {
            throw invalid("expected State and each hidden Snapshot field exactly once in layout order", at: expression)
        }
        guard state.arguments.map({ $0.label?.sourceIdentifierName }) == fields.map(\.label) else {
            throw invalid("expected every public State field exactly once in layout order", at: state)
        }
        return (state.arguments, Array(snapshot.arguments.dropFirst()))
    }

    private static func validateInitial(_ expression: ExprSyntax, fields: [Field], hidden: [String]) throws {
        let input = try constructor(expression, fields: fields, hidden: hidden)
        for (field, argument) in zip(fields, input.publicValues) {
            guard initializedValue(argument.expression, field: field, name: field.slot) else {
                throw invalid("initial State field '\(field.label)' must use its initialized slot", at: argument)
            }
        }
        for (slot, argument) in zip(hidden, input.hiddenValues) {
            guard FieldIdentityProjection.directName(argument.expression, slot) else {
                throw invalid("initial hidden field '\(slot)' must use its initialized slot", at: argument)
            }
        }
    }

    private static func validateSuccessor(_ expression: ExprSyntax, fields: [Field], hidden: [String]) throws {
        let input = try constructor(expression, fields: fields, hidden: hidden)
        for (field, argument) in zip(fields, input.publicValues) {
            guard successorValue(argument.expression, field: field) else {
                throw invalid("successor State field '\(field.label)' must use its update or carry its original value", at: argument)
            }
        }
        for (slot, argument) in zip(hidden, input.hiddenValues) {
            guard let (replacement, previous) = coalescing(argument.expression),
                  FieldIdentityProjection.directName(replacement, slot),
                  FieldIdentityProjection.qualified(previous, root: "state", member: slot) else {
                throw invalid("successor hidden field '\(slot)' must use its update or carry its original value", at: argument)
            }
        }
    }

    private static func successorValue(_ expression: ExprSyntax, field: Field) -> Bool {
        let update: ExprSyntax
        if field.checksOffsets {
            guard let conditional = ParserSession.swiftConditional(expression),
                  FieldIdentityProjection.directName(conditional.condition, "_carry_" + field.slot),
                  previousValue(conditional.then, field: field) else { return false }
            update = conditional.else
        } else {
            update = expression
        }
        guard let (replacement, previous) = coalescing(update), previousValue(previous, field: field) else { return false }
        if !field.projects && !field.checksOffsets {
            return FieldIdentityProjection.directName(replacement, field.slot)
        }
        guard let attempt = ungroup(replacement).as(TryExprSyntax.self), attempt.questionOrExclamationMark == nil,
              let map = attempt.expression.as(FunctionCallExprSyntax.self), map.arguments.isEmpty,
              FieldIdentityProjection.qualified(map.calledExpression, root: field.slot, member: "map"),
              map.additionalTrailingClosures.isEmpty, let conversion = map.trailingClosure, conversion.signature == nil,
              conversion.statements.count == 1,
              let value = conversion.statements.first.flatMap(FieldIdentityProjection.expression) else { return false }
        return initializedValue(value, field: field, name: "$0")
    }

    private static func previousValue(_ expression: ExprSyntax, field: Field) -> Bool {
        guard let access = expression.as(MemberAccessExprSyntax.self), access.declName.argumentNames == nil,
              access.declName.baseName.sourceIdentifierName == field.label, let state = access.base else { return false }
        return FieldIdentityProjection.qualified(state, root: "state", member: "state")
    }

    private static func initializedValue(_ expression: ExprSyntax, field: Field, name: String) -> Bool {
        if !field.projects && !field.checksOffsets {
            return FieldIdentityProjection.directName(expression, name)
        }
        guard let attempt = expression.as(TryExprSyntax.self), attempt.questionOrExclamationMark == nil,
              let call = attempt.expression.as(FunctionCallExprSyntax.self),
              let access = call.calledExpression.as(MemberAccessExprSyntax.self),
              let receiver = access.base else { return false }
        if field.projects {
            let helpers = ["_nativeAuthoredString", "_nativeAuthoredStringKeyedDictionary", "_nativeCheckedProjection"]
            return helpers.contains(access.declName.baseName.text)
                && FieldIdentityProjection.libraryCall(call, named: access.declName.baseName.text)
                && call.arguments.count == 1 && call.arguments.first?.label == nil
                && call.arguments.first.map { FieldIdentityProjection.directName($0.expression, name) } == true
        }
        return access.declName.baseName.text == "_checkingOffsets" && access.declName.argumentNames == nil
            && call.arguments.isEmpty && call.trailingClosure == nil && call.additionalTrailingClosures.isEmpty
            && FieldIdentityProjection.directName(ungroup(receiver), name)
    }

    private static func call(_ expression: ExprSyntax, named name: String) -> FunctionCallExprSyntax? {
        guard let call = expression.as(FunctionCallExprSyntax.self),
              FieldIdentityProjection.directName(call.calledExpression, name),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
        return call
    }

    private static func coalescing(_ expression: ExprSyntax) -> (ExprSyntax, ExprSyntax)? {
        if let infix = expression.as(InfixOperatorExprSyntax.self),
           infix.operator.as(BinaryOperatorExprSyntax.self)?.operator.text == "??" {
            return (infix.leftOperand, infix.rightOperand)
        }
        guard let sequence = expression.as(SequenceExprSyntax.self), sequence.elements.count == 3 else { return nil }
        let elements = Array(sequence.elements)
        guard elements[1].as(BinaryOperatorExprSyntax.self)?.operator.text == "??" else { return nil }
        return (elements[0], elements[2])
    }

    private static func ungroup(_ expression: ExprSyntax) -> ExprSyntax {
        guard let tuple = expression.as(TupleExprSyntax.self), tuple.elements.count == 1,
              let element = tuple.elements.first, element.label == nil, element.trailingComma == nil else { return expression }
        return element.expression
    }

    private static func invalid(_ reason: String, at syntax: some SyntaxProtocol) -> SourceParseDiagnostic {
        .init(message: "Invalid generated State construction: \(reason).", source: syntax)
    }
}

/// Follow the initial result sink through the generated initializer scopes. Failure outcomes use a different sink.
private final class NativeInitialPublication: SyntaxVisitor {
    private var publications: [FunctionCallExprSyntax] = []

    func snapshot(selection: String?) -> ExprSyntax? {
        guard publications.count == 1, let append = publications.first,
              let value = append.arguments.last?.expression else { return nil }
        guard let selection else { return value }
        guard FieldIdentityProjection.directName(value, "candidate"),
              let appendItem = codeBlockItem(containing: append),
              let branch = appendItem.parent?.as(CodeBlockItemListSyntax.self)?.parent?.as(CodeBlockSyntax.self)?.parent?
                  .as(IfExprSyntax.self),
              branch.elseBody == nil, branch.body.statements.count == 1,
              branch.conditions.count == 1, let condition = branch.conditions.first?.condition.as(ExprSyntax.self),
              let projected = condition.as(TryExprSyntax.self), projected.questionOrExclamationMark == nil,
              let invariant = projected.expression.as(FunctionCallExprSyntax.self),
              FieldIdentityProjection.qualified(invariant.calledExpression, root: "Self", member: selection),
              invariant.arguments.first?.label?.text == "in",
              invariant.arguments.first.map({ FieldIdentityProjection.directName($0.expression, "candidate") }) == true else { return nil }
        return candidate(before: branch)
    }

    private func candidate(before branch: IfExprSyntax) -> ExprSyntax? {
        guard let item = codeBlockItem(containing: branch),
              let siblings = item.parent?.as(CodeBlockItemListSyntax.self),
              let index = siblings.firstIndex(where: { $0.id == item.id }), index != siblings.startIndex,
              let declaration = siblings[siblings.index(before: index)].item.as(VariableDeclSyntax.self),
              declaration.bindingSpecifier.text == "let", declaration.bindings.count == 1,
              let binding = declaration.bindings.first,
              binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "candidate" else { return nil }
        return binding.initializer?.value
    }

    private func codeBlockItem(containing expression: some ExprSyntaxProtocol) -> CodeBlockItemSyntax? {
        let parent = expression.parent?.as(ExpressionStmtSyntax.self)?.parent ?? expression.parent
        return parent?.as(CodeBlockItemSyntax.self)
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if FieldIdentityProjection.libraryCall(node, named: "_visitNativeInitialBranch") {
            return .visitChildren
        }
        let arguments = Array(node.arguments)
        if FieldIdentityProjection.libraryCall(node, named: "_appendNativeOutcome"),
           arguments.count == 2, arguments[0].label == nil, arguments[1].label == nil,
           let result = arguments[0].expression.as(InOutExprSyntax.self),
           FieldIdentityProjection.directName(result.expression, "result") {
            publications.append(node)
        }
        return .skipChildren
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
}
