import SwiftSyntax
import SwiftTLA

/// Bind the final step's executable uses to the independently captured authored rows.
struct FieldIdentityOperationSyntax {
    private struct Operand {
        let local: String
        let type: [String]
        let origin: [String]

        func matches(_ value: ExprSyntax, from metatype: ExprSyntax) -> Bool {
            FieldIdentityProjection.directName(value, local) && tokens(metatype) == origin + [".", "self"]
        }
    }

    private typealias Statements = ArraySlice<CodeBlockItemSyntax>
    private typealias Alias = (name: String, type: [String])

    private let plan: NativeFieldIdentityPlan
    private let action: ActionID
    private let body: CodeBlockSyntax
    private let declarations: [EnumDeclSyntax]
    private let qualifiesSet: Bool
    private var occurrence = 0
    private var verifiedDeclarations: Set<String> = []
    private var pending: [IRAction]
    private var site: BinderID?

    static func validate(
        _ plan: NativeFieldIdentityPlan, action: CompiledAction, body: CodeBlockSyntax, machine: StructDeclSyntax, qualifiesSet: Bool
    ) throws {
        let declarations = machine.memberBlock.members.compactMap { $0.decl.as(EnumDeclSyntax.self) }
        var validator = Self(plan: plan, action: action.id, body: body, declarations: declarations,
            qualifiesSet: qualifiesSet, pending: [action.body])
        try validator.validateRows()
    }

    private mutating func validateRows() throws {
        // Captures and the success terminal have their own structural checks.
        let writeCount = plan.writeCount
        let discardsScope = plan.hasDisabledExit && writeCount != 0
        let terminalCount = plan.terminal.count + (discardsScope ? 2 : 1)
        var statements = Array(body.statements)[...].dropFirst(plan.entryReads.count).dropLast(terminalCount)
        if writeCount != 0 {
            let begin = try call(take(&statements), local: "_scope0", named: "_nativeBeginFieldWrites", labels: [nil])
            guard begin.first.map(tokens) == [position(0), ".", "self"] else { throw mismatch("incorrect starting write scope") }
        }
        if (plan.lastCheckedWrite ?? 0) > 0 {
            let begin = try call(take(&statements), local: "_writeCheckpoint", named: "_nativeWriteHistoryCheckpoint", labels: [nil])
            let cleanup = try take(&statements)
            guard begin.first.map(tokens) == ["context"], tokens(cleanup) == [
                "defer", "{", "SwiftTLA", ".", "_nativeRewindWriteHistory", "(", "&", "context", ",", "to", ":", "_writeCheckpoint", ")", "}"
            ] else { throw mismatch("incorrect scoped failure history") }
        }
        for row in plan.rows {
            switch row {
            case .require(let condition): try validateGuard(condition, statements: &statements)
            case .write(let write):
                try validateWrite(write, statements: &statements)
            }
        }
        if writeCount != 0 {
            try declaration(position(writeCount), conforms: "_NativeTerminalWritePosition", aliases: [])
        }
        let prefixes = ["_FieldOccurrence", "_FieldPredicate", "_FieldPosition"].map { "\($0)\(action.ordinal)_" }
        let names = declarations.map(\.name.text).filter { name in prefixes.contains { name.hasPrefix($0) } }
        guard statements.isEmpty, Set(names) == verifiedDeclarations else { throw mismatch("unexpected operation or write site") }
    }

    private mutating func validateGuard(_ condition: NativeFieldIdentityPlan.Value, statements: inout Statements) throws {
        let input = try operand(condition, statements: &statements)
        let site = "_FieldPredicate\(action.ordinal)_\(occurrence)"
        occurrence += 1
        try declaration(site, conforms: "_NativeFieldPredicateSite", aliases: [("Condition", input.origin)])
        let syntax = try take(&statements)
        guard let guardSyntax = syntax.item.as(GuardStmtSyntax.self), guardSyntax.conditions.count == 1,
              case .expression(let condition)? = guardSyntax.conditions.first?.condition,
              guardSyntax.body.statements.count == 1,
              let rejection = guardSyntax.body.statements.first?.item.as(ReturnStmtSyntax.self)?.expression,
              tokens(rejection) == ["false"] else { throw mismatch("incorrect emitted guard", at: syntax) }
        let args = try arguments(condition, named: "_nativeFieldPredicate", labels: [nil, "from", "at"])
        guard input.matches(args[0], from: args[1]), tokens(args[2]) == [site, ".", "self"] else {
            throw mismatch("the guard must consume its authored operand", at: syntax)
        }
    }

    private mutating func validateWrite(_ write: NativeFieldIdentityPlan.Write, statements: inout Statements) throws {
        site = try nextWrite(to: write.target)
        let index = write.ordinal
        let mutation = plan.deferredCollectionWrites[index]
        let value: NativeFieldIdentityPlan.Value
        if let mutation {
            guard let pending = write.value.mutation, pending.operation == mutation else { throw mismatch("incorrect staged mutation") }
            value = pending.member
        } else {
            value = write.value
        }
        let input = try operand(value, recording: write, statements: &statements)
        let local = "_write\(index)"
        let origin = try writeType(write.target, index)
        let field = try fieldType(write.target)
        var aliases: [Alias] = [("Source", input.origin), ("Field", field), ("Next", [position(index + 1)])]
        let conformance: String
        let helper: String
        if let mutation {
            let typeName: String
            switch mutation {
            case .insert: typeName = "_NativeFieldSetInsertion"
            case .remove: typeName = "_NativeFieldSetRemoval"
            case .append: typeName = "_NativeFieldSequenceAppend"
            }
            aliases.append(("Mutation", generic(typeName, input.type)))
            conformance = index == 0 ? "_NativeStartCollectionWritePosition" : "_NativeCollectionWritePosition"
            helper = "_nativeStageFieldMutation"
        } else {
            conformance = index == 0 ? "_NativeStartWritePosition" : "_NativeWritePosition"
            helper = "_nativeWriteField"
        }
        try declaration(position(index), conforms: conformance, aliases: aliases)
        let args = try call(take(&statements), local: local, named: helper, labels: [nil, "from", "at", "in"])
        guard input.matches(args[0], from: args[1]), tokens(args[2]) == origin + [".", "self"],
              tokens(args[3]) == ["_scope\(index)"] else { throw mismatch("the write must consume its authored value") }
        let advance = try call(take(&statements), local: "_scope\(index + 1)", named: "_nativeAdvanceFieldWrites", labels: [nil, "after"])
        guard tokens(advance[0]) == ["consume", "_scope\(index)"], tokens(advance[1]) == [local] else {
            throw mismatch("the write must advance its own scope")
        }
        if let last = plan.lastCheckedWrite, index < last {
            try validateHistory(take(&statements), write: write, origin: origin)
        }
    }

    private mutating func nextWrite(to target: VariableID) throws -> BinderID {
        while let node = pending.popLast() {
            switch node {
            case .define(.write(let binder, let destination, _), _, let child) where destination == target:
                pending.append(child)
                return binder
            case .and(let lhs, let rhs):
                pending.append(rhs)
                pending.append(lhs)
            case .guard_, .assign, .unchanged: continue
            default: throw mismatch("unexpected scheduled definition in the typed step")
            }
        }
        throw mismatch("missing scheduled write")
    }

    private func validateHistory(_ statement: CodeBlockItemSyntax, write: NativeFieldIdentityPlan.Write, origin: [String]) throws {
        guard let record = Self.expression(statement), let site else { throw mismatch("missing reached write") }
        let args = try arguments(record, named: "_nativeRecordReachedWrite", labels: [nil, "binding", "target", "value"])
        guard tokens(args[0]) == ["&", "context"], tokens(args[1]) == [String(site.ordinal)],
              tokens(args[2]) == [String(write.target.ordinal)] else { throw mismatch("incorrect reached write site") }
        let deferred = plan.deferredCollectionWrites[write.ordinal] != nil
        let read = try arguments(args[3], named: "_nativeFieldHistoryValue",
            labels: deferred ? [nil, "from", "state"] : [nil, "from"], throwing: true)
        guard tokens(read[0]) == ["_write\(write.ordinal)"], tokens(read[1]) == origin + [".", "self"],
              !deferred || tokens(read[2]) == ["state"] else { throw mismatch("history must read the reached write") }
    }

    private mutating func operand(
        _ value: NativeFieldIdentityPlan.Value, recording write: NativeFieldIdentityPlan.Write? = nil, statements: inout Statements
    ) throws -> Operand {
        switch value {
        case .read(.entry(let field)):
            return try Operand(local: "_entry\(field.ordinal)", type: typeTokens(of: field),
                origin: generic("_NativeEntry", fieldType(field)))
        case .read(.parameter(let binder)):
            guard let parameter = plan.parameter, binder == parameter.binder else {
                throw mismatch("unknown action argument origin")
            }
            return Operand(local: parameter.local, type: nativeIntTypeTokens, origin: [parameter.site(in: action)])
        case .read(.write(let field, let ordinal)):
            return try Operand(local: "_write\(ordinal)", type: typeTokens(of: field), origin: writeType(field, ordinal))
        case .integer(let number):
            let literal: [String]
            if number == Int.min {
                literal = ["SwiftTLA", ".", "_nativeIntMinimum", "(", ")"]
            } else if number < 0 {
                literal = ["-", String(number.magnitude)]
            } else {
                literal = [String(number)]
            }
            return try self.literal(literal, type: nativeIntTypeTokens, statements: &statements)
        case .boolean(let flag):
            return try literal([String(flag)], type: nativeBoolTypeTokens, statements: &statements)
        default:
            return try operation(value, recording: write, statements: &statements)
        }
    }

    private mutating func literal(_ spelling: [String], type: [String], statements: inout Statements) throws -> Operand {
        let (site, local) = nextOccurrence()
        try declaration(site, conforms: nil, aliases: [])
        let args = try call(take(&statements), local: local, named: "_nativeFieldLiteral", labels: [nil, "at"])
        guard tokens(args[0]) == spelling + ["as"] + type, tokens(args[1]) == [site, ".", "self"] else {
            throw mismatch("a literal must use the authored value at its own site")
        }
        return Operand(local: local, type: type, origin: generic("_NativeFieldLiteral", type, [site]))
    }

    private mutating func operation(
        _ value: NativeFieldIdentityPlan.Value, recording write: NativeFieldIdentityPlan.Write?, statements: inout Statements
    ) throws -> Operand {
        let operation = try primitive(value)
        let children = value.children
        let lhs = try operand(children[0], recording: write, statements: &statements)
        if operation.lazy { return try lazy(operation, lhs: lhs, rhs: children[1], recording: write, statements: &statements) }
        let rhs = try children.dropFirst().first.map { try operand($0, recording: write, statements: &statements) }
        let (site, local) = nextOccurrence()
        let aliases: [Alias] = rhs.map { [("Left", lhs.origin), ("Right", $0.origin)] } ?? [("Operand", lhs.origin)]
        try declaration(site, conforms: rhs == nil ? "_NativeFieldUnarySite" : "_NativeFieldBinarySite", aliases: aliases)
        let type = operation.result ?? lhs.type
        let origin = generic("_NativeFieldComputation", type, [site])
        let labels: [String?] = rhs == nil ? [nil, "from", "at"] : [nil, "from", nil, "from", "at"]
        let args: [ExprSyntax]
        if operation.throwing, let write {
            args = try recordedOperation(operation.name, local: local, origin: origin, write: write, labels: labels, statements: &statements)
        } else {
            args = try call(take(&statements), local: local, named: operation.name, labels: labels, throwing: operation.throwing)
        }
        guard lhs.matches(args[0], from: args[1]), let use = args.last, tokens(use) == [site, ".", "self"],
              rhs.map({ $0.matches(args[2], from: args[3]) }) ?? true else {
            throw mismatch("a primitive must consume its authored operands in order")
        }
        return Operand(local: local, type: type, origin: origin)
    }

    private mutating func lazy(
        _ operation: Primitive, lhs: Operand, rhs: NativeFieldIdentityPlan.Value, recording write: NativeFieldIdentityPlan.Write?,
        statements: inout Statements
    ) throws -> Operand {
        let localDeclaration = try take(&statements)
        let syntax = try take(&statements)
        guard let branch = Self.expression(syntax)?.as(IfExprSyntax.self), branch.conditions.count == 1,
              case .expression(let condition)? = branch.conditions.first?.condition,
              case .codeBlock(let skipped)? = branch.elseBody else {
            throw mismatch("expected the short-circuit branch and its skipped result", at: syntax)
        }
        var reachedBody = Array(branch.body.statements)[...]
        let right = try operand(rhs, recording: write, statements: &reachedBody)
        let (site, local) = nextOccurrence()
        try declaration(site, conforms: "_NativeFieldBinarySite", aliases: [("Left", lhs.origin), ("Right", right.origin)])
        let type = nativeBoolTypeTokens
        let origin = generic("_NativeFieldComputation", type, [site])
        let result = try binding(localDeclaration, local: local)
        let arguments = try arguments(condition, named: operation.name + "ReachesRight", labels: [nil, "from", "at"])
        guard result.initializer == nil, result.typeAnnotation.map({ tokens($0.type) }) == generic("_NativeFieldValue", origin),
              lhs.matches(arguments[0], from: arguments[1]), tokens(arguments[2]) == [site, ".", "self"],
              reachedBody.count == 1, let reached = reachedBody.first, skipped.statements.count == 1,
              let skipped = skipped.statements.first else {
            throw mismatch("the right operand must be evaluated only inside its short-circuit branch", at: syntax)
        }
        try validateBooleanResult(reached, local: local, helper: "_nativeFieldBooleanRight", input: right, site: site)
        try validateBooleanResult(skipped, local: local, helper: "_nativeFieldBooleanLeft", input: lhs, site: site)
        return Operand(local: local, type: type, origin: origin)
    }

    private func validateBooleanResult(
        _ statement: CodeBlockItemSyntax, local: String, helper: String, input: Operand, site: String
    ) throws {
        guard let expression = Self.expression(statement), let assignment = Self.assignment(expression),
              FieldIdentityProjection.directName(assignment.0, local) else {
            throw mismatch("the short-circuit branch must assign its own result", at: statement)
        }
        let args = try arguments(assignment.1, named: helper, labels: [nil, "from", "at"])
        guard input.matches(args[0], from: args[1]), tokens(args[2]) == [site, ".", "self"] else {
            throw mismatch("the short-circuit branch must return its authored operand", at: statement)
        }
    }

    private func recordedOperation(
        _ name: String, local: String, origin: [String], write: NativeFieldIdentityPlan.Write, labels: [String?], statements: inout Statements
    ) throws -> [ExprSyntax] {
        let localBinding = try binding(take(&statements), local: local)
        let syntax = try take(&statements)
        guard localBinding.initializer == nil, localBinding.typeAnnotation.map({ tokens($0.type) }) == generic("_NativeFieldValue", origin),
              let body = syntax.item.as(DoStmtSyntax.self), body.body.statements.count == 1, body.catchClauses.count == 1,
              let expression = body.body.statements.first.flatMap(Self.expression),
              let assignment = Self.assignment(expression), FieldIdentityProjection.directName(assignment.0, local),
              let failure = body.catchClauses.first, failure.catchItems.map(tokens) == [
                  ["let", "failure", "as", "NativeMachineEvaluationError", "where", "SwiftTLA", ".",
                   "_nativeIsModelEvaluationFailure", "(", "failure", ")"]
              ],
              failure.body.statements.count == 2, let record = failure.body.statements.first.flatMap(Self.expression),
              let thrown = failure.body.statements.last?.item.as(ThrowStmtSyntax.self),
              FieldIdentityProjection.directName(thrown.expression, "failure") else {
            throw mismatch("missing failure recording at the authored operation", at: syntax)
        }
        let recording = try arguments(record, named: "_nativeRecordReachedWriteFailure",
            labels: [nil, "action", "branch", "site", "target", "reason"])
        guard let site, tokens(recording[0]) == ["&", "context"], tokens(recording[1]) == [String(action.ordinal)],
              tokens(recording[2]) == ["0"], tokens(recording[3]) == [String(site.ordinal)],
              tokens(recording[4]) == [String(write.target.ordinal)], tokens(recording[5]) == ["failure"] else {
            throw mismatch("incorrect ordered failure context", at: syntax)
        }
        return try arguments(assignment.1, named: name, labels: labels, throwing: true)
    }
}

extension FieldIdentityOperationSyntax {
    private struct Primitive {
        let name: String
        let result: [String]?
        let throwing: Bool
        let lazy: Bool

        init(_ name: String, result: [String]? = nil, throwing: Bool = false, lazy: Bool = false) {
            self.name = "_nativeField" + name
            self.result = result
            self.throwing = throwing
            self.lazy = lazy
        }
    }

    private func primitive(_ value: NativeFieldIdentityPlan.Value) throws -> Primitive {
        switch value {
        case .add: .init("Add", throwing: true)
        case .subtract: .init("Subtract", throwing: true)
        case .multiply: .init("Multiply", throwing: true)
        case .quotient: .init("Quotient", throwing: true)
        case .remainder: .init("Remainder", throwing: true)
        case .negate: .init("Negate", throwing: true)
        case .equal: .init("Equal", result: nativeBoolTypeTokens)
        case .notEqual: .init("NotEqual", result: nativeBoolTypeTokens)
        case .lessThan: .init("Less", result: nativeBoolTypeTokens)
        case .lessOrEqual: .init("LessOrEqual", result: nativeBoolTypeTokens)
        case .greaterThan: .init("Greater", result: nativeBoolTypeTokens)
        case .greaterOrEqual: .init("GreaterOrEqual", result: nativeBoolTypeTokens)
        case .not: .init("Not", result: nativeBoolTypeTokens)
        case .and: .init("And", throwing: true, lazy: true)
        case .or: .init("Or", throwing: true, lazy: true)
        case .insert: .init("Insert")
        case .remove: .init("Remove")
        case .append: .init("Append")
        case .integer, .boolean, .read: throw mismatch("expected an operation site")
        }
    }

    private mutating func nextOccurrence() -> (String, String) {
        let index = occurrence
        occurrence += 1
        return ("_FieldOccurrence\(action.ordinal)_\(index)", "_operand\(index)")
    }

    private func position(_ index: Int) -> String { "_FieldPosition\(action.ordinal)_\(index)" }

    private func fieldType(_ id: VariableID) throws -> [String] {
        guard let marker = plan.markers[id] else { throw mismatch("unknown projected field") }
        return ["State", ".", marker]
    }

    private func writeType(_ field: VariableID, _ index: Int) throws -> [String] {
        try generic("_NativeWrite", fieldType(field), [position(index)])
    }

    private func typeTokens(of field: VariableID) throws -> [String] {
        switch plan.fieldTypes[field] {
        case .int: nativeIntTypeTokens
        case .bool: nativeBoolTypeTokens
        case .set(.int): setType(nativeIntTypeTokens)
        case .set(.bool): setType(nativeBoolTypeTokens)
        case .array(.int): ["["] + nativeIntTypeTokens + ["]"]
        case .array(.bool): ["["] + nativeBoolTypeTokens + ["]"]
        default: throw mismatch("unknown type of projected field")
        }
    }

    private func setType(_ element: [String]) -> [String] {
        (qualifiesSet ? ["Swift", ".", "Set", "<"] : ["Set", "<"]) + element + [">"]
    }

    private func generic(_ name: String, _ parameters: [String]...) -> [String] {
        ["SwiftTLA", ".", name, "<"] + Array(parameters.joined(separator: [","])) + [">"]
    }

    private mutating func declaration(_ name: String, conforms protocolName: String?, aliases: [Alias]) throws {
        let candidates = declarations.filter { $0.name.text == name }
        let inherited = protocolName.map { [["SwiftTLA", ".", $0]] } ?? []
        guard candidates.count == 1, let declaration = candidates.first, declaration.modifiers.map(\.name.text) == ["private"],
              declaration.attributes.isEmpty, declaration.genericParameterClause == nil, declaration.genericWhereClause == nil,
              (declaration.inheritanceClause?.inheritedTypes.map({ tokens($0.type) }) ?? []) == inherited,
              declaration.memberBlock.members.count == aliases.count,
              verifiedDeclarations.insert(name).inserted else { throw mismatch("incorrect or duplicated site declaration '\(name)'") }
        for (member, expected) in zip(declaration.memberBlock.members, aliases) {
            guard let alias = member.decl.as(TypeAliasDeclSyntax.self), alias.name.text == expected.name,
                  alias.attributes.isEmpty, alias.modifiers.isEmpty, alias.genericParameterClause == nil, alias.genericWhereClause == nil,
                  tokens(alias.initializer.value) == expected.type else {
                throw mismatch("site '\(name)' must retain its authored \(expected.name)", at: member)
            }
        }
    }

    private func take(_ statements: inout Statements) throws -> CodeBlockItemSyntax {
        guard let statement = statements.popFirst() else { throw mismatch("a required executable operand is missing") }
        return statement
    }

    private func binding(_ statement: CodeBlockItemSyntax, local: String) throws -> PatternBindingSyntax {
        guard let variable = statement.item.as(VariableDeclSyntax.self), variable.bindingSpecifier.text == "let",
              variable.attributes.isEmpty, variable.modifiers.isEmpty, variable.bindings.count == 1,
              let binding = variable.bindings.first, binding.accessorBlock == nil,
              binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == local else {
            throw mismatch("expected operand binding '\(local)'", at: statement)
        }
        return binding
    }

    private func call(
        _ statement: CodeBlockItemSyntax, local: String, named name: String, labels: [String?], throwing: Bool = false
    ) throws -> [ExprSyntax] {
        let binding = try binding(statement, local: local)
        guard binding.typeAnnotation == nil, let initializer = binding.initializer?.value else {
            throw mismatch("expected the direct initializer of '\(local)'", at: statement)
        }
        return try arguments(initializer, named: name, labels: labels, throwing: throwing)
    }

    private func arguments(
        _ source: ExprSyntax, named name: String, labels: [String?], throwing: Bool = false
    ) throws -> [ExprSyntax] {
        let expression: ExprSyntax
        if throwing {
            guard let attempt = source.as(TryExprSyntax.self), attempt.questionOrExclamationMark == nil else {
                throw mismatch("the primitive '\(name)' must propagate its error", at: source)
            }
            expression = attempt.expression
        } else {
            expression = source
        }
        guard let call = expression.as(FunctionCallExprSyntax.self), FieldIdentityProjection.libraryCall(call, named: name),
              call.arguments.map({ $0.label?.text }) == labels else {
            throw mismatch("expected the real operand of '\(name)'", at: source)
        }
        return call.arguments.map(\.expression)
    }

    private static func expression(_ item: CodeBlockItemSyntax) -> ExprSyntax? {
        item.item.as(ExprSyntax.self) ?? item.item.as(ExpressionStmtSyntax.self)?.expression
    }

    private static func assignment(_ expression: ExprSyntax) -> (ExprSyntax, ExprSyntax)? {
        if let infix = expression.as(InfixOperatorExprSyntax.self), infix.operator.is(AssignmentExprSyntax.self) {
            return (infix.leftOperand, infix.rightOperand)
        }
        guard let sequence = expression.as(SequenceExprSyntax.self), sequence.elements.count == 3 else { return nil }
        let parts = Array(sequence.elements)
        guard parts[1].is(AssignmentExprSyntax.self) else { return nil }
        return (parts[0], parts[2])
    }

    private func mismatch(_ detail: String) -> SourceParseDiagnostic { mismatch(detail, at: body) }

    private func mismatch(_ detail: String, at syntax: some SyntaxProtocol) -> SourceParseDiagnostic {
        FieldIdentityProjection.invalid(detail, at: syntax)
    }
}

private func tokens(_ syntax: some SyntaxProtocol) -> [String] {
    syntax.tokens(viewMode: .sourceAccurate).map(\.text)
}
