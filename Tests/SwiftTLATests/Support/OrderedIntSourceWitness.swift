import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
import SwiftTLACheckedModel
import struct SwiftTLACheckedModel.Model
import SwiftTLAGateCore
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// An independent reading of Int initializers and ordered writes in authored models.
///
/// Tests compare this hand-written reading with the checked process or the atomic source specification.
/// No product build runs the witness.
enum OrderedIntSourceWitness {
    private typealias Component = OrderedIntSourceComponent

    /// Compares the parser's reading of one model in a source file with this witness.
    static func verify(source: String, declarationNamed name: String,
                       shared: [String: DeclSyntax] = [:]) throws {
        let file = Parser.parse(source: source)
        guard let model = file.statements.lazy.compactMap({ $0.item.as(StructDeclSyntax.self) })
            .first(where: { $0.name.text == name }) else {
            throw SourceParseDiagnostic(message: "No struct model named \(name).", source: file)
        }
        let processes = model.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .filter { structAttribute("Process", in: $0.attributes) != nil }
        if processes.isEmpty {
            var target = LinkedDeclarations.Target()
            target.syntax = shared
            target.byName = shared.mapValues { .source($0.trimmedDescription) }
            target.imports = shared.keys.sorted().compactMap { shared[$0].map(Gate.foldedLink) }
            let links = LinkedDeclarations(TLAStandardLibrary.linked, target: target)
            let parsed = try CompiledModel(declaration: model, links: links).parsedSpecification
            try verifyStruct(model, parsed: parsed)
        } else {
            let result = Gate.check(declaration: model)
            guard let checked = result.model else { throw structMismatch("algorithms.authoredProcess") }
            try verifyProcessStruct(model, checked: checked)
        }
    }

    /// Reads the struct's Int initializers, turns and branch layout directly from Swift syntax.
    /// Guards and fields other than Int and the process's Int arrays are outside the comparison.
    static func verifyStruct(_ model: StructDeclSyntax, parsed: TLASpec) throws {
        let members = model.memberBlock.members.map(\.decl)
        let fields = authoredFields(members)
        let state = fields.filter { $0.state }
        let inputs = fields.filter { !$0.state }
        let variables = parsed.variables.filter { $0.origin == .source }
        guard state.map({ $0.name }) == variables.map(\.name) else { throw structMismatch("variables.authoredFields") }
        let methods = members.compactMap { $0.as(FunctionDeclSyntax.self) }
        guard methods.allSatisfy({ structAttribute("Process", in: $0.attributes) == nil }), parsed.sourceAlgorithms.isEmpty else {
            throw structMismatch("algorithms.authoredProcess")
        }
        let scalarTypes = ["Int", "Swift.Int"], arrayTypes = ["[Int]", "[Swift.Int]"]
        var initialScope = StructScope()
        initialScope.ints = Set(inputs.filter { scalarTypes.contains($0.type ?? "") }.map { $0.name })
        for (field, variable) in zip(state, variables) where scalarTypes.contains(field.type ?? "") {
            guard let initial = field.initial, let expected = initialScope.read(initial) else {
                throw structMismatch("variables.\(field.name).authoredInitializer")
            }
            try verifyInitializers([.variable(root: field.name, initialization: expressionInitializer(expected))],
                actual: [(variable.name, variable.initialization)], path: "variables.authoredIntInitializers")
            initialScope.ints.insert(field.name)
        }
        let scope = StructScope(fields: Set(state.map { $0.name }),
            ints: Set(fields.filter { scalarTypes.contains($0.type ?? "") }.map { $0.name }),
            arrays: Set(fields.filter { arrayTypes.contains($0.type ?? "") }.map { $0.name }))
        let actions = try members.compactMap { member -> (String, CodeBlockItemListSyntax)? in
            guard let method = member.as(FunctionDeclSyntax.self), structAttribute("Action", in: method.attributes) != nil
            else { return nil }
            guard let body = method.body else { throw structMismatch("actions.\(method.name.text).authoredSyntax") }
            // The action takes its name from the method, or from `@TLAName`.
            var label = method.name.sourceIdentifierName
            if let marker = structAttribute("TLAName", in: method.attributes) {
                guard let arguments = marker.arguments?.as(LabeledExprListSyntax.self), arguments.count == 1,
                      let argument = arguments.first, argument.label == nil,
                      let written = argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue else {
                    throw structMismatch("actions.\(method.name.text).authoredSyntax")
                }
                label = written
            }
            return (label, body.statements)
        }
        guard actions.map({ $0.0 }) == parsed.sourceAtomicSteps.map({ $0.model.label.name }) else {
            throw structMismatch("actions.authoredLabels")
        }
        for ((label, source), actual) in zip(actions, parsed.sourceAtomicSteps) {
            guard matchStructBody(Array(source)[...], actual.model.statements[...], scope: scope) else {
                throw structMismatch("actions.\(label).authoredSyntax")
            }
        }
    }

    /// Compare the independent syntax witness with the original checked process.
    /// Mutating the syntax must leave the checked IDs and continuations fixed.
    static func verifyProcessStruct(_ model: StructDeclSyntax, checked: Model) throws {
        let members = model.memberBlock.members.map(\.decl)
        let fields = authoredFields(members)
        let state = fields.filter { $0.state }
        let inputs = fields.filter { !$0.state }
        let variables = checked.fields.filter { $0.storage == .state }
        guard state.map({ $0.name }) == variables.map(\.name.swift) else {
            throw structMismatch("variables.authoredFields")
        }
        let methods = members.compactMap { $0.as(FunctionDeclSyntax.self) }
        let processes = methods.filter { structAttribute("Process", in: $0.attributes) != nil }
        guard processes.count == 1, let declaration = processes.first,
              checked.processes.count == 1, let process = checked.processes.first else {
            throw structMismatch("algorithms.authoredProcess")
        }
        let inputNames = inputs.map { $0.name }
        guard Set(inputNames).count == inputNames.count, inputNames == checked.settings.map(\.name.swift) else {
            throw structMismatch("variables.authoredInputs")
        }
        let parameters = Dictionary(uniqueKeysWithValues: inputNames.map { ($0, ParameterReference(name: $0)) })
        let initializer = try readStructInitializers(members)
        if let initializer {
            for input in inputs {
                guard initializer[input.name]?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == input.name else {
                    throw structMismatch("variables.authoredInputs")
                }
            }
        }
        let scalarTypes = ["Int", "Swift.Int"], arrayTypes = ["[Int]", "[Swift.Int]"]
        var initialScope = StructScope()
        initialScope.parameters = parameters
        initialScope.ints = Set(inputs.filter { scalarTypes.contains($0.type ?? "") }.map { $0.name })
        initialScope.arrays = Set(inputs.filter { arrayTypes.contains($0.type ?? "") }.map { $0.name })
        for (field, variable) in zip(state, variables) {
            let scalar = scalarTypes.contains(field.type ?? ""), array = arrayTypes.contains(field.type ?? "")
            guard scalar || array else { continue }
            let write = initializer?[field.name]
            let path = scalar ? "variables.authoredIntInitializers" : "variables.authoredArrayInitializers"
            guard field.initial == nil || write == nil, let initial = field.initial ?? write,
                  let expected = scalar ? initialScope.read(initial) : initialScope.readArray(initial),
                  case .value(let actual) = variable.start,
                  variable.type == (scalar ? .int : .array(.int)),
                  checkedValue(actual, model: checked, scope: initialScope) == expected else {
                throw structMismatch(path)
            }
            if scalar { initialScope.ints.insert(field.name) }
            else { initialScope.arrays.insert(field.name) }
        }
        let scope = StructScope(fields: Set(state.map { $0.name }),
            ints: Set(fields.filter { scalarTypes.contains($0.type ?? "") }.map { $0.name }),
            arrays: Set(fields.filter { arrayTypes.contains($0.type ?? "") }.map { $0.name }), parameters: parameters)
        try verifyCheckedProcess(declaration, methods: methods, model: checked, process: process, scope: scope)
    }

    private static func localSymbol(_ id: LocalID) -> String { "__checked_local_\(id.index)" }

    private static func oneBased(_ offset: StateExpr) -> StateExpr? {
        if case .value(.int(let value)) = offset { return value < Int.max ? .int(value + 1) : nil }
        return .add(offset, .int(1))
    }

    // Express the checked expressions in the witness's symbolic value vocabulary.
    // References are recovered by their typed declaration IDs, not source text.
    private static func checkedValue(_ expr: SwiftTLACheckedModel.Expr, model: Model, scope: StructScope) -> StateExpr? {
        switch expr.kind {
        case .int(let value): return .int(value)
        case .bool(let value): return .value(.bool(value))
        case .field(let field):
            guard model.fields.indices.contains(field.index) else { return nil }
            let declaration = model.fields[field.index]
            guard declaration.type == expr.type else { return nil }
            return .variable(declaration.name.swift)
        case .setting(let setting):
            guard model.settings.indices.contains(setting.index),
                  let parameter = scope.parameters[model.settings[setting.index].name.swift] else { return nil }
            return .parameter(parameter)
        case .local(let local):
            let name = localSymbol(local)
            guard model.locals.indices.contains(local.index), model.locals[local.index].type == expr.type,
                  scope.localInts.values.contains(name) else { return nil }
            return .variable(name)
        case .arrayLiteral(let items):
            let values = items.compactMap { checkedValue($0, model: model, scope: scope) }
            guard values.count == items.count else { return nil }
            let literals = values.compactMap { value -> TLAValue? in
                if case .value(let literal) = value { return literal }
                return nil
            }
            if literals.count == values.count { return .value(.tuple(literals)) }
            return .tupleLiteral(values)
        case .apply(let operation, let operands):
            let values = operands.compactMap { checkedValue($0, model: model, scope: scope) }
            guard values.count == operands.count else { return nil }
            if operation == .arrayCount, values.count == 1 { return .tupleLength(values[0]) }
            guard values.count == 2 else { return nil }
            let lhs = values[0], rhs = values[1]
            switch operation {
            case .intAdd: return .add(lhs, rhs)
            case .intSubtract: return .subtract(lhs, rhs)
            case .intMultiply: return .multiply(lhs, rhs)
            case .equal: return .equal(lhs, rhs)
            case .notEqual: return .notEqual(lhs, rhs)
            case .intLess: return .lessThan(lhs, rhs)
            case .intLessOrEqual: return .lessOrEqual(lhs, rhs)
            case .intGreater: return .greaterThan(lhs, rhs)
            case .intGreaterOrEqual: return .greaterOrEqual(lhs, rhs)
            case .arraySubscript: return oneBased(rhs).map { .tupleDynamicAccess(lhs, $0) }
            case .arrayAppending: return .tupleAppend(lhs, rhs)
            case .arrayRemovingAt: return oneBased(rhs).map { .tupleRemoving(lhs, $0) }
            default: return nil
            }
        default: return nil
        }
    }

    // The two checked swap operands are bound once in source order. Both
    // element reads name the original array; the second write uses the first.
    private static func checkedSwap(_ value: SwiftTLACheckedModel.Expr, field: FieldID, model: Model, scope: StructScope) -> StateExpr? {
        guard case .binding(let left, let i, let nested) = value.kind,
              case .binding(let right, let j, let body) = nested.kind, left != right,
              case .apply(.arraySetting, let final) = body.kind, final.count == 3,
              case .apply(.arraySetting, let first) = final[0].kind, first.count == 3,
              first[0].kind == .field(field), first[1].kind == .local(right), final[1].kind == .local(left),
              case .apply(.arraySubscript, let leftRead) = first[2].kind, leftRead.count == 2,
              leftRead[0].kind == .field(field), leftRead[1].kind == .local(left),
              case .apply(.arraySubscript, let rightRead) = final[2].kind, rightRead.count == 2,
              rightRead[0].kind == .field(field), rightRead[1].kind == .local(right),
              let x = checkedValue(i, model: model, scope: scope).flatMap(oneBased),
              let y = checkedValue(j, model: model, scope: scope).flatMap(oneBased) else { return nil }
        return .tupleSwapping(.variable(model.fields[field.index].name.swift), x, y)
    }

    private static func matchCheckedWrite(_ source: ExprSyntax, _ statement: Stmt, model: Model, scope: StructScope) -> Bool {
        guard case .assign(let field, let rhs, _) = statement, model.fields.indices.contains(field.index) else { return false }
        let name = model.fields[field.index].name.swift
        if case .apply(.arraySetting, let terms) = rhs.kind, terms.count == 3, terms[0].kind == .field(field),
           let position = checkedValue(terms[1], model: model, scope: scope).flatMap(oneBased),
           let value = checkedValue(terms[2], model: model, scope: scope) {
            return matchWrittenValue(source, root: name, index: position, value: value, scope: scope, checksArrays: true)
        }
        guard let value = checkedSwap(rhs, field: field, model: model, scope: scope)
            ?? checkedValue(rhs, model: model, scope: scope) else { return false }
        return matchWrittenValue(source, root: name, index: nil, value: value, scope: scope, checksArrays: true)
    }

    private typealias AuthoredField = (name: String, state: Bool, type: String?, initial: ExprSyntax?)

    private static func authoredFields(_ members: [DeclSyntax]) -> [AuthoredField] {
        members.compactMap { member -> AuthoredField? in
            guard let property = member.as(VariableDeclSyntax.self),
                  !property.modifiers.contains(where: { ["static", "class"].contains($0.name.text) }),
                  property.bindings.count == 1, let binding = property.bindings.first, binding.accessorBlock == nil,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName else { return nil }
            let initial = binding.initializer?.value
            let type = binding.typeAnnotation?.type.tokens(viewMode: .sourceAccurate).map(\.text).joined()
                ?? (initial.flatMap(integer) == nil ? nil : "Int")
            return (name, property.bindingSpecifier.text == "var", type, initial)
        }
    }

    private static func readStructInitializers(_ members: [DeclSyntax]) throws -> [String: ExprSyntax]? {
        let initializers = members.compactMap { $0.as(InitializerDeclSyntax.self) }
        guard initializers.count <= 1 else { throw structMismatch("variables.authoredInitializer") }
        guard let initializer = initializers.first else { return nil }
        guard let body = initializer.body else { throw structMismatch("variables.authoredInitializer") }
        var result: [String: ExprSyntax] = [:]
        for item in body.statements {
            guard let expression = expression(in: item), let assignment = structAssignment(expression),
                  assignment.operation == "=", let target = structReference(assignment.left), result[target] == nil else {
                throw structMismatch("variables.authoredInitializer")
            }
            result[target] = assignment.right
        }
        return result
    }

    private static func verifyCheckedProcess(
        _ declaration: FunctionDeclSyntax,
        methods: [FunctionDeclSyntax],
        model: Model, process: Model.Process,
        scope: StructScope
    ) throws {
        guard let marker = structAttribute("Process", in: declaration.attributes), let body = declaration.body,
              declaration.signature.parameterClause.parameters.isEmpty else { throw structMismatch("algorithms.authoredProcess") }
        // The process takes its name from the function, or from `@TLAName`.
        guard marker.arguments == nil else { throw structMismatch("algorithms.authoredProcess") }
        let name: String
        if let renamed = structAttribute("TLAName", in: declaration.attributes) {
            guard let arguments = renamed.arguments?.as(LabeledExprListSyntax.self), arguments.count == 1,
                  let first = arguments.first, first.label == nil,
                  let label = first.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue else {
                throw structMismatch("algorithms.authoredProcess")
            }
            name = label
        } else {
            name = declaration.name.sourceIdentifierName
        }
        let location = "algorithms.\(name)"
        let awaited = OrderedIntProcessAwaits(viewMode: .sourceAccurate)
        awaited.walk(body.statements)
        guard !awaited.hasUnsupportedCall, !awaited.names.isEmpty,
              Set(awaited.names).count == awaited.names.count else { throw structMismatch("\(location).authoredLabels") }
        let methodsByName = Dictionary(grouping: methods, by: { $0.name.sourceIdentifierName })
        let turns = try awaited.names.map { name -> (label: String, declaration: FunctionDeclSyntax) in
            guard let candidates = methodsByName[name], candidates.count == 1, let turn = candidates.first,
                  hasPlainEffects(turn), turn.signature.parameterClause.parameters.isEmpty else {
                throw structMismatch("\(location).authoredLabels")
            }
            if let marker = structAttribute("TLAName", in: turn.attributes) {
                guard let arguments = marker.arguments?.as(LabeledExprListSyntax.self), arguments.count == 1,
                      let argument = arguments.first, argument.label == nil,
                      let label = argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue else {
                    throw structMismatch("\(location).authoredLabels")
                }
                return (label, turn)
            }
            return (name, turn)
        }
        guard (process.name.tla ?? process.name.swift) == name, process.family == nil,
              let plan = process.plan, process.steps.count == turns.count, plan.turns.count == turns.count,
              plan.turns.map(\.sourceLabel) == turns.map({ $0.label }) else {
            throw structMismatch("\(location).authoredLabels")
        }
        for (index, authored) in turns.enumerated() {
            let label = authored.label, turn = plan.turns[index]
            let action = model.actions[process.steps[index]]
            let path = "actions.\(label).authoredSyntax"
            guard let source = authored.declaration.body?.statements,
                  case .when(let condition, _)? = action.body.first,
                  case .apply(.equal, let operands) = condition.kind,
                  operands.map(\.kind) == [.field(process.position), .enumCase(index, [])] else { throw structMismatch(path) }
            var statements = Array(action.body.dropFirst())
            // A turn that can `return .pending` first keeps each field it writes, so a pending return that changed
            // nothing waits instead of stepping (see `matchCheckedReturn`).
            var scope = scope
            if authored.declaration.body?.tokens(viewMode: .sourceAccurate).contains(where: { $0.text == "pending" }) == true {
                while case .local(let id, let kept, _)? = statements.first, case .field(let field) = kept.kind,
                      scope.before[field] == nil {
                    scope.before[field] = id
                    statements.removeFirst()
                }
            }
            let resultType = authored.declaration.signature.returnClause?.type.trimmedDescription ?? "Void"
            let matches: Bool
            if ["Void", "()"].contains(resultType) {
                matches = matchCheckedBody(Array(source), statements, model: model, turn: turn, scope: scope)
            } else if ["Bool", "Bool?", "Progress<Bool>", "Progress<Void>"].contains(resultType) {
                if source.count == 1, let item = source.first, let value = expression(in: item), !value.is(IfExprSyntax.self) {
                    matches = matchCheckedReturn(value, statements, turn: turn, model: model, scope: scope)
                } else {
                    matches = matchCheckedBody(Array(source), statements, model: model, turn: turn, scope: scope)
                }
            } else {
                matches = false
            }
            guard matches else { throw structMismatch(path) }
        }
    }

    private static func matchCheckedBody(
        _ source: [CodeBlockItemSyntax], _ actual: [Stmt], model: Model,
        turn: Model.Process.Plan.Turn, scope initialScope: StructScope, endsTurn: Bool = true
    ) -> Bool {
        var remaining = actual[...]
        var scope = initialScope
        for index in source.indices {
            let item = source[index]
            if let returned = item.item.as(ReturnStmtSyntax.self) {
                guard let value = returned.expression else { return Array(remaining) == turn.completed }
                return matchCheckedReturn(value, Array(remaining), turn: turn, model: model, scope: scope)
            }
            guard let statement = remaining.popFirst() else { return false }
            if let local = item.item.as(VariableDeclSyntax.self), local.bindingSpecifier.text == "let",
               local.bindings.count == 1, let binding = local.bindings.first,
               let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
               let initializer = binding.initializer?.value, let expected = scope.read(initializer),
               case .local(let id, let rhs, _) = statement {
                let symbol = localSymbol(id)
                guard model.locals.indices.contains(id.index), model.locals[id.index].type == .int,
                      !scope.localInts.values.contains(symbol), checkedValue(rhs, model: model, scope: scope) == expected else { return false }
                scope.localInts[name] = symbol
                continue
            }
            guard let expression = expression(in: item) else { return false }
            if let branch = expression.as(IfExprSyntax.self) {
                if branch.tokens(viewMode: .sourceAccurate).contains(where: { $0.tokenKind == .keyword(.return) }) {
                    let continuation = Array(source.dropFirst(index + 1))
                    return remaining.isEmpty && matchCheckedBranch(branch, statement, continuation: continuation,
                        model: model, turn: turn, scope: scope, endsTurn: endsTurn)
                }
                guard matchCheckedBranch(branch, statement, continuation: [], model: model, turn: turn, scope: scope,
                    endsTurn: false) else { return false }
                scope.wrote(assignedFields([statement]))
            } else if expression.as(MacroExpansionExprSyntax.self)?.macroName.text == "when" {
                guard case .when = statement else { return false }
            } else {
                guard matchCheckedWrite(expression, statement, model: model, scope: scope) else { return false }
                scope.wrote(assignedFields([statement]))
            }
        }
        return Array(remaining) == (endsTurn ? turn.completed : [])
    }

    private static func matchCheckedBranch(
        _ branch: IfExprSyntax, _ statement: Stmt, continuation: [CodeBlockItemSyntax],
        model: Model, turn: Model.Process.Plan.Turn, scope: StructScope, endsTurn: Bool
    ) -> Bool {
        guard case .branch(_, let yes, let no, _) = statement,
              matchCheckedBody(Array(branch.body.statements) + continuation, yes, model: model, turn: turn, scope: scope, endsTurn: endsTurn) else { return false }
        switch branch.elseBody {
        case .codeBlock(let fallback)?:
            return matchCheckedBody(Array(fallback.statements) + continuation, no, model: model, turn: turn, scope: scope, endsTurn: endsTurn)
        case .ifExpr(let next)?:
            return no.count == 1 && matchCheckedBranch(next, no[0], continuation: continuation, model: model, turn: turn, scope: scope, endsTurn: endsTurn)
        case nil:
            return matchCheckedBody(continuation, no, model: model, turn: turn, scope: scope, endsTurn: endsTurn)
        }
    }

    private static func matchCheckedReturn(
        _ source: ExprSyntax, _ actual: [Stmt], turn: Model.Process.Plan.Turn, model: Model, scope: StructScope
    ) -> Bool {
        if source.is(NilLiteralExprSyntax.self) { return actual == (turn.absent ?? turn.otherwise ?? turn.completed) }
        if let member = source.as(MemberAccessExprSyntax.self), member.base == nil, member.declName.argumentNames == nil {
            if member.declName.baseName.text == "none" { return actual == (turn.absent ?? turn.otherwise ?? turn.completed) }
            if member.declName.baseName.text == "pending" { return matchPendingWait(actual, scope: scope) }
        }
        let result: ExprSyntax
        if let call = source.as(FunctionCallExprSyntax.self), let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           member.base == nil, member.declName.argumentNames == nil, call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
           ["completed", "some"].contains(member.declName.baseName.text) {
            if call.arguments.isEmpty && member.declName.baseName.text == "completed" { return actual == turn.completed }
            guard call.arguments.count == 1, let argument = call.arguments.first, argument.label == nil else { return false }
            result = argument.expression
        } else {
            result = source
        }
        guard let predicate = readProcessBoolean(result, scope: scope), let otherwise = turn.otherwise else { return false }
        if actual.count == 1, case .branch(let condition, let yes, let no, _) = actual[0] {
            return checkedValue(condition, model: model, scope: scope) == predicate && yes == turn.completed && no == otherwise
        }
        if case .value(.bool(let known)) = predicate { return actual == (known ? turn.completed : otherwise) }
        return false
    }

    /// A `return .pending` on a path that wrote nothing is `#when(false)`: the process waits. On a path that wrote fields
    /// it is `#when` one of them, in field order, differs from the value the turn kept when it began.
    private static func matchPendingWait(_ actual: [Stmt], scope: StructScope) -> Bool {
        guard actual.count == 1, case .when(let test, _) = actual[0] else { return false }
        if scope.written.isEmpty { return test.kind == .bool(false) }
        func terms(_ expr: SwiftTLACheckedModel.Expr) -> [SwiftTLACheckedModel.Expr] {
            if case .apply(.or, let operands) = expr.kind, operands.count == 2 { return terms(operands[0]) + terms(operands[1]) }
            return [expr]
        }
        let changed = terms(test)
        let fields = scope.written.sorted { $0.index < $1.index }
        guard changed.count == fields.count else { return false }
        return zip(changed, fields).allSatisfy { term, field in
            guard case .apply(.notEqual, let operands) = term.kind, operands.count == 2,
                  let kept = scope.before[field] else { return false }
            return operands[0].kind == .field(field) && operands[1].kind == .local(kept)
        }
    }

    /// The fields the checked statements assign, through both arms of each branch.
    private static func assignedFields(_ statements: [Stmt]) -> [FieldID] {
        statements.flatMap { statement -> [FieldID] in
            switch statement {
            case .assign(let field, _, _): return [field]
            case .branch(_, let yes, let no, _): return assignedFields(yes) + assignedFields(no)
            default: return []
            }
        }
    }

    private static func structAttribute(_ name: String, in attributes: AttributeListSyntax) -> AttributeSyntax? {
        attributes.compactMap { $0.as(AttributeSyntax.self) }.first {
            [name, "SwiftTLAMacros." + name].contains($0.attributeName.trimmedDescription)
        }
    }

    private static func expression(in item: CodeBlockItemSyntax) -> ExprSyntax? {
        let expression = item.item.as(ExprSyntax.self) ?? item.item.as(ExpressionStmtSyntax.self)?.expression
        // `try` says how Swift leaves the method. It is no part of the step.
        if let marked = expression?.as(TryExprSyntax.self), marked.questionOrExclamationMark == nil { return marked.expression }
        return expression
    }

    /// No effects, or the plain word `throws`.
    private static func hasPlainEffects(_ method: FunctionDeclSyntax) -> Bool {
        guard let effects = method.signature.effectSpecifiers else { return true }
        return effects.tokens(viewMode: .sourceAccurate).map(\.text) == ["throws"]
    }

    private struct StructScope {
        var fields: Set<String> = []
        var ints: Set<String> = []
        var arrays: Set<String> = []
        var parameters: [String: ParameterReference] = [:]
        var localInts: [String: String] = [:]
        /// The local each field is kept in when a turn that can pend begins.
        var before: [FieldID: LocalID] = [:]
        /// The fields this path of the turn has written so far.
        var written: [FieldID] = []

        mutating func wrote(_ fields: [FieldID]) {
            for field in fields where !written.contains(field) { written.append(field) }
        }

        func read(_ syntax: ExprSyntax) -> StateExpr? {
            OrderedIntSourceWitness.value(syntax, root: { expression in
                guard let name = OrderedIntSourceWitness.structReference(expression) else { return nil }
                if expression.is(DeclReferenceExprSyntax.self), let local = localInts[name] { return local }
                return ints.contains(name) && parameters[name] == nil ? name : nil
            }, structLeaf: { expression in
                if let name = OrderedIntSourceWitness.structReference(expression), ints.contains(name),
                   localInts[name] == nil, let parameter = parameters[name] { return .parameter(parameter) }
                if let length = expression.as(MemberAccessExprSyntax.self), length.declName.baseName.text == "count",
                   let base = length.base, let array = arrayReference(base) {
                    return .tupleLength(array)
                }
                guard let read = expression.as(SubscriptCallExprSyntax.self), let array = arrayReference(read.calledExpression),
                      let position = position(read.arguments) else { return nil }
                return .tupleDynamicAccess(array, position)
            })
        }

        func arrayName(_ syntax: ExprSyntax) -> String? {
            guard let name = OrderedIntSourceWitness.structReference(syntax), arrays.contains(name),
                  !syntax.is(DeclReferenceExprSyntax.self) || localInts[name] == nil else { return nil }
            return name
        }

        func arrayReference(_ syntax: ExprSyntax) -> StateExpr? {
            guard let name = arrayName(syntax) else { return nil }
            return parameters[name].map(StateExpr.parameter) ?? .variable(name)
        }

        func readArray(_ syntax: ExprSyntax) -> StateExpr? {
            if let array = arrayReference(syntax) { return array }
            if let literal = syntax.as(ArrayExprSyntax.self) {
                let items = literal.elements.compactMap { read($0.expression) }
                guard items.count == literal.elements.count else { return nil }
                let values = items.compactMap { item -> TLAValue? in
                    if case .value(let value) = item { return value }
                    return nil
                }
                if values.count == items.count { return .value(.tuple(values)) }
                return .tupleLiteral(items)
            }
            if let empty = syntax.as(FunctionCallExprSyntax.self), empty.arguments.isEmpty, empty.trailingClosure == nil,
               ["[Int]", "[Swift.Int]"].contains(empty.calledExpression.tokens(viewMode: .sourceAccurate).map(\.text).joined()) {
                return .value(.tuple([]))
            }
            return nil
        }

        func position(_ arguments: LabeledExprListSyntax, label: String? = nil) -> StateExpr? {
            guard arguments.count == 1, let argument = arguments.first, argument.label?.text == label else { return nil }
            return position(argument.expression)
        }

        func position(_ syntax: ExprSyntax) -> StateExpr? {
            guard let offset = read(syntax) else { return nil }
            if case .value(.int(let value)) = offset, value < Int.max { return .int(value + 1) }
            return .add(offset, .int(1))
        }
    }

    private static func structReference(_ expression: ExprSyntax) -> String? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) { return reference.baseName.sourceIdentifierName }
        guard let member = expression.as(MemberAccessExprSyntax.self),
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" else { return nil }
        return member.declName.baseName.sourceIdentifierName
    }

    private static func matchStructBody(
        _ source: ArraySlice<CodeBlockItemSyntax>,
        _ actual: ArraySlice<AlgorithmStatementModel>,
        scope: StructScope
    ) -> Bool {
        var actual = actual
        for index in source.indices {
            let item = source[index]
            guard let statement = actual.popFirst() else { return false }
            if let local = item.item.as(VariableDeclSyntax.self), local.bindingSpecifier.text == "let",
               local.bindings.count == 1, let binding = local.bindings.first,
               let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
               let expression = binding.initializer?.value, let value = scope.read(expression),
               case .letBinding(.local(let binder), let rhs, let body) = statement {
                guard rhs == value, !scope.fields.contains(binder), !scope.ints.contains(binder),
                      !scope.arrays.contains(binder), !scope.localInts.values.contains(binder) else { return false }
                var nested = scope
                nested.localInts[name] = binder
                return matchStructBody(source.suffix(from: source.index(after: index)),
                    body[...], scope: nested) && actual.isEmpty
            }
            guard let expression = expression(in: item) else { return false }
            if let branch = expression.as(IfExprSyntax.self) {
                guard matchStructBranch(branch, statement, scope: scope) else { return false }
            } else if expression.as(MacroExpansionExprSyntax.self)?.macroName.text == "when" {
                guard case .when = statement else { return false }
            } else {
                guard matchStructWrite(expression, statement, scope: scope, checksArrays: false) else { return false }
            }
        }
        return actual.isEmpty
    }

    private static func matchStructBranch(
        _ branch: IfExprSyntax,
        _ actual: AlgorithmStatementModel,
        scope: StructScope
    ) -> Bool {
        guard case .ifElse(_, let yes, let no) = actual,
              matchStructBody(Array(branch.body.statements)[...], yes[...], scope: scope) else { return false }
        switch branch.elseBody {
        case .codeBlock(let fallback)?:
            return matchStructBody(Array(fallback.statements)[...], no[...], scope: scope)
        case .ifExpr(let next)?:
            return no.count == 1 && matchStructBranch(next, no[0], scope: scope)
        case nil: return no.isEmpty
        }
    }

    private static func readProcessBoolean(_ syntax: ExprSyntax, scope: StructScope) -> StateExpr? {
        if let literal = syntax.as(BooleanLiteralExprSyntax.self) { return .value(.bool(literal.literal.text == "true")) }
        guard let parts = structOperands(syntax) else { return nil }
        let comparisons = ["==", "!=", "<", "<=", ">", ">="]
        let matches = parts.indices.filter { index in
            parts[index].as(BinaryOperatorExprSyntax.self).map { comparisons.contains($0.operator.text) } == true
        }
        guard matches.count == 1, let split = matches.first, split > 0, split < parts.count - 1,
              let left = scope.read(structExpression(parts[..<split])),
              let right = scope.read(structExpression(parts[(split + 1)...])),
              let comparison = parts[split].as(BinaryOperatorExprSyntax.self)?.operator.text else { return nil }
        switch comparison {
        case "==": return .equal(left, right)
        case "!=": return .notEqual(left, right)
        case "<": return .lessThan(left, right)
        case "<=": return .lessOrEqual(left, right)
        case ">": return .greaterThan(left, right)
        case ">=": return .greaterOrEqual(left, right)
        default: return nil
        }
    }

    private static func matchStructWrite(
        _ source: ExprSyntax, _ actual: AlgorithmStatementModel, scope: StructScope, checksArrays: Bool
    ) -> Bool {
        guard case .set(let target, let value) = actual else { return false }
        switch target {
        case .element(.root(let root), let position):
            return matchWrittenValue(source, root: root, index: position, value: value, scope: scope, checksArrays: checksArrays)
        case .root(let root):
            return matchWrittenValue(source, root: root, index: nil, value: value, scope: scope, checksArrays: checksArrays)
        default: return false
        }
    }

    private static func matchWrittenValue(
        _ source: ExprSyntax, root target: String, index: StateExpr?, value: StateExpr,
        scope: StructScope, checksArrays: Bool
    ) -> Bool {
        guard scope.fields.contains(target) else { return false }
        if let position = index {
            guard checksArrays, let assignment = structAssignment(source), assignment.operation == "=",
                  let subscriptCall = assignment.left.as(SubscriptCallExprSyntax.self),
                  scope.arrayName(subscriptCall.calledExpression) == target else { return false }
            return scope.position(subscriptCall.arguments) == position && scope.read(assignment.right) == value
        }
        if let call = source.as(FunctionCallExprSyntax.self),
           let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
           scope.arrayName(base) == target {
            switch member.declName.baseName.text {
            case "append":
                guard call.arguments.count == 1, let argument = call.arguments.first, argument.label == nil,
                      let element = scope.read(argument.expression) else { return false }
                return value == .tupleAppend(.variable(target), element)
            case "remove":
                guard let position = scope.position(call.arguments, label: "at") else { return false }
                return value == .tupleRemoving(.variable(target), position)
            case "swapAt" where checksArrays:
                guard call.arguments.count == 2, call.arguments.allSatisfy({ $0.label == nil }),
                      let first = call.arguments.first.flatMap({ scope.position($0.expression) }),
                      let second = call.arguments.last.flatMap({ scope.position($0.expression) }) else { return false }
                return value == .tupleSwapping(.variable(target), first, second)
            default:
                return false
            }
        }
        guard let assignment = structAssignment(source), structReference(assignment.left) == target,
              !assignment.left.is(DeclReferenceExprSyntax.self) || scope.localInts[target] == nil else { return false }
        if checksArrays, scope.arrays.contains(target) {
            return assignment.operation == "=" && scope.readArray(assignment.right) == value
        }
        if !scope.ints.contains(target) { return assignment.operation == "=" }
        guard let expected = scope.read(assignment.right) else { return false }
        switch assignment.operation {
        case "=": return value == expected
        case "+=": return value == .add(.variable(target), expected)
        case "-=": return value == .subtract(.variable(target), expected)
        default: return false
        }
    }

    private static func structAssignment(_ expression: ExprSyntax) -> (left: ExprSyntax, operation: String, right: ExprSyntax)? {
        guard let parts = structOperands(expression), parts.count >= 3 else { return nil }
        let operation = parts[1].is(AssignmentExprSyntax.self) ? "=" : parts[1].as(BinaryOperatorExprSyntax.self)?.operator.text
        guard let operation else { return nil }
        return (parts[0], operation, structExpression(parts.dropFirst(2)))
    }

    private static func structOperands(_ expression: ExprSyntax) -> [ExprSyntax]? {
        if let infix = expression.as(InfixOperatorExprSyntax.self) { return [infix.leftOperand, infix.operator, infix.rightOperand] }
        return expression.as(SequenceExprSyntax.self).map { Array($0.elements) }
    }

    private static func structExpression(_ parts: ArraySlice<ExprSyntax>) -> ExprSyntax {
        parts.count == 1 ? parts[parts.startIndex] : ExprSyntax(SequenceExprSyntax(elements: ExprListSyntax(parts)))
    }

    private static func structMismatch(_ path: String) -> CompilationDiagnostic {
        .init(code: .unsupportedGeneratedValueShape, stage: .validation, path: path,
            expected: "the authored struct field and action order and the Int writes and reads at each reached statement",
            actual: "the parsed struct action or initializer differs from the independent source reading",
            nextSafeAction: "Inspect this struct syntax-to-source-model translation.")
    }

    private static func verifyInitializers(_ expected: [Component],
                                          actual: [(String, VariableInitialization)], path: String) throws {
        guard expected.count == actual.count, zip(expected, actual).allSatisfy({ source, actual in
            guard case .variable(let root, let initialization) = source else { return false }
            return root == actual.0 && initialization == actual.1
        }) else {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation, path: path,
                expected: "the authored deterministic Int initializers in declaration and operand order",
                actual: "the parsed initializers change a declaration, value, read, or checked addition",
                nextSafeAction: "Report this initializer translation failure.")
        }
    }

    private static func expressionInitializer(_ value: StateExpr) -> VariableInitialization {
        if case .value(let literal) = value { return .value(literal) }
        return .expression(value)
    }

    private static func initializerValue(_ syntax: ExprSyntax, root: (ExprSyntax) -> String?)
        -> (value: StateExpr, formal: Bool)? {
        if let number = integer(syntax) { return (.value(.int(number)), false) }
        if let root = root(syntax) {
            return (.variable(root), true)
        }
        if let prefix = syntax.as(PrefixOperatorExprSyntax.self),
           ["+", "-"].contains(prefix.operator.text),
           let operand = initializerValue(prefix.expression, root: root), !operand.formal,
           case .value(.int(let number)) = operand.value {
            if prefix.operator.text == "+" { return operand }
            let negative = 0.subtractingReportingOverflow(number)
            return negative.overflow ? nil : (.value(.int(negative.partialValue)), false)
        }
        if let member = syntax.as(MemberAccessExprSyntax.self),
           ["Int", "Swift.Int"].contains(member.base?.tokens(viewMode: .sourceAccurate)
                .map(\.sourceIdentifierName).joined() ?? "") {
            switch member.declName.baseName.sourceIdentifierName {
            case "min": return (.value(.int(Int.min)), false)
            case "max": return (.value(.int(Int.max)), false)
            default: return nil
            }
        }
        if let group = syntax.as(TupleExprSyntax.self), group.elements.count == 1,
           let element = group.elements.first, element.label == nil {
            return initializerValue(element.expression, root: root)
        }
        if let call = syntax.as(FunctionCallExprSyntax.self),
           ["Expr", "SwiftTLA.Expr", "Expr<Int>", "SwiftTLA.Expr<Int>",
            "Expr<Swift.Int>", "SwiftTLA.Expr<Swift.Int>"].contains(call.calledExpression
                .tokens(viewMode: .sourceAccurate).map(\.sourceIdentifierName).joined()),
           call.arguments.count == 1, let argument = call.arguments.first, argument.label == nil,
           call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
           let operand = initializerValue(argument.expression, root: root), !operand.formal {
            return (operand.value, true)
        }
        let operands: [ExprSyntax]
        if let infix = syntax.as(InfixOperatorExprSyntax.self) {
            operands = [infix.leftOperand, infix.operator, infix.rightOperand]
        } else if let sequence = syntax.as(SequenceExprSyntax.self) {
            operands = Array(sequence.elements)
        } else { return nil }
        guard operands.count >= 3, operands.count % 2 == 1,
              stride(from: 1, to: operands.count, by: 2).allSatisfy({
                  operands[$0].as(BinaryOperatorExprSyntax.self)?.operator.text == "+"
              }) else { return nil }
        let split = operands.count - 2
        let left = ExprSyntax(SequenceExprSyntax(elements: ExprListSyntax(operands[..<split])))
        let leftSyntax = split == 1 ? operands[0] : left
        guard let lhs = initializerValue(leftSyntax, root: root),
              let rhs = initializerValue(operands[split + 1], root: root) else { return nil }
        if lhs.formal || rhs.formal { return (.add(lhs.value, rhs.value), true) }
        guard case .value(.int(let first)) = lhs.value,
              case .value(.int(let second)) = rhs.value else { return nil }
        let sum = first.addingReportingOverflow(second)
        return sum.overflow ? nil : (.value(.int(sum.partialValue)), false)
    }

    private static func integer(_ syntax: ExprSyntax) -> Int? {
        let literal: IntegerLiteralExprSyntax
        let sign: String
        if let prefix = syntax.as(PrefixOperatorExprSyntax.self), prefix.operator.text == "-",
           let operand = prefix.expression.as(IntegerLiteralExprSyntax.self) {
            literal = operand
            sign = "-"
        } else if let operand = syntax.as(IntegerLiteralExprSyntax.self) {
            literal = operand
            sign = ""
        } else { return nil }
        let text = literal.literal.text.replacingOccurrences(of: "_", with: "")
        let radix: Int
        switch text.prefix(2) {
        case "0b": radix = 2
        case "0o": radix = 8
        case "0x": radix = 16
        default: radix = 10
        }
        let digits = radix == 10 ? text : String(text.dropFirst(2))
        return Int(sign + digits, radix: radix)
    }

    private static func value(_ syntax: ExprSyntax, root: (ExprSyntax) -> String?,
                              type: CompiledValueType = .int,
                              structLeaf: ((ExprSyntax) -> StateExpr?)? = nil) -> StateExpr? {
        if let leaf = structLeaf?(syntax) { return leaf }
        if type == .int, let scalar = initializerValue(syntax, root: root) { return scalar.value }
        if let group = syntax.as(TupleExprSyntax.self), group.elements.count == 1,
           let element = group.elements.first { return value(element.expression, root: root, type: type, structLeaf: structLeaf) }
        if type == .int, let prefix = syntax.as(PrefixOperatorExprSyntax.self),
           ["+", "-"].contains(prefix.operator.text),
           let operand = value(prefix.expression, root: root),
           case .value(.int(let number)) = operand {
            if prefix.operator.text == "+" { return operand }
            let result = 0.subtractingReportingOverflow(number)
            return result.overflow ? nil : .value(.int(result.partialValue))
        }
        if type == .set(.int), let call = syntax.as(FunctionCallExprSyntax.self),
           call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty {
            if ["IntRange", "SwiftTLA.IntRange"].contains(call.calledExpression.trimmedDescription),
               call.arguments.count == 2, let first = call.arguments.first, first.label == nil,
               let last = call.arguments.last, last.label?.text == "through",
               let lower = value(first.expression, root: root), let upper = value(last.expression, root: root) {
                return .integerRange(lower, upper)
            }
            if call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "If",
               call.arguments.count == 3,
               call.arguments.first?.label == nil,
               call.arguments.dropFirst().first?.label?.text == "then",
               call.arguments.last?.label?.text == "else" {
                let arguments = Array(call.arguments)
                guard let condition = value(arguments[0].expression, root: root, type: .bool),
                      let yes = value(arguments[1].expression, root: root, type: type),
                      let no = value(arguments[2].expression, root: root, type: type) else { return nil }
                return .ifThenElse(condition, yes, no)
            }
            if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
               member.declName.baseName.text == "literal",
               let generic = member.base?.as(GenericSpecializationExprSyntax.self),
               generic.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == "SetExpr",
               generic.genericArgumentClause.arguments.count == 1,
               generic.genericArgumentClause.arguments.first?.argument.as(IdentifierTypeSyntax.self)?.name.text == "Int",
               call.arguments.allSatisfy({ $0.label == nil }) {
                let members = call.arguments.compactMap { value($0.expression, root: root) }
                guard members.count == call.arguments.count, members.allSatisfy(initialDomainMember) else { return nil }
                return .setLiteral(members)
            }
        }
        let operands: [ExprSyntax]
        if let infix = syntax.as(InfixOperatorExprSyntax.self) {
            operands = [infix.leftOperand, infix.operator, infix.rightOperand]
        } else if let sequence = syntax.as(SequenceExprSyntax.self) {
            operands = Array(sequence.elements)
        } else { return nil }
        if type != .int, operands.count == 3,
           let operation = operands[1].as(BinaryOperatorExprSyntax.self)?.operator.text,
           let lhs = value(operands[0], root: root), let rhs = value(operands[2], root: root),
           initialLeaf(lhs), initialLeaf(rhs) {
            if type == .set(.int), operation == "...",
               case .value = lhs, case .value = rhs { return .integerRange(lhs, rhs) }
            if type == .bool, operation == "==" {
                // shortcut: raw Swift comparisons and fallible children need typed source evaluation before widening.
                if case .variable = lhs { return .equal(lhs, rhs) }
                if case .variable = rhs { return .equal(lhs, rhs) }
            }
            return nil
        }
        guard type == .int, operands.count >= 3, operands.count % 2 == 1 else { return nil }
        let operations = stride(from: 1, to: operands.count, by: 2).compactMap { index -> (Int, String, Int)? in
            guard let operation = operands[index].as(BinaryOperatorExprSyntax.self)?.operator.text,
                  ["+", "-", "*", "/", "%"].contains(operation) else { return nil }
            return (index, operation, operation == "+" || operation == "-" ? 0 : 1)
        }
        guard operations.count == (operands.count - 1) / 2,
              let split = operations.min(by: { $0.2 == $1.2 ? $0.0 > $1.0 : $0.2 < $1.2 }) else { return nil }
        func operand(_ elements: ArraySlice<ExprSyntax>) -> StateExpr? {
            guard let first = elements.first else { return nil }
            let expression = elements.count == 1 ? first
                : ExprSyntax(SequenceExprSyntax(elements: ExprListSyntax(elements)))
            return value(expression, root: root, structLeaf: structLeaf)
        }
        guard let lhs = operand(operands[..<split.0]),
              let rhs = operand(operands[(split.0 + 1)...]) else { return nil }
        if case .value(.int(let left)) = lhs, case .value(.int(let right)) = rhs {
            let result: (partialValue: Int, overflow: Bool)
            switch split.1 {
            case "+": result = left.addingReportingOverflow(right)
            case "-": result = left.subtractingReportingOverflow(right)
            case "*": result = left.multipliedReportingOverflow(by: right)
            case "/":
                guard right != 0 else { return nil }
                result = left.dividedReportingOverflow(by: right)
            case "%":
                guard right != 0 else { return nil }
                result = left.remainderReportingOverflow(dividingBy: right)
            default: return nil
            }
            return result.overflow ? nil : .value(.int(result.partialValue))
        }
        switch split.1 {
        case "+": return .add(lhs, rhs)
        case "-" where structLeaf != nil: return .subtract(lhs, rhs)
        case "*" where structLeaf != nil: return .multiply(lhs, rhs)
        default: return nil
        }
    }

    private static func initialDomainMember(_ expression: StateExpr) -> Bool {
        if case .add(let lhs, let rhs) = expression {
            // Literal-only Swift additions evaluate before the DSL constructs its members.
            return !expression.freeVariableNames.isEmpty
                && initialDomainMember(lhs) && initialDomainMember(rhs)
        }
        return initialLeaf(expression)
    }

    private static func initialLeaf(_ expression: StateExpr) -> Bool {
        switch expression {
        case .value(.int), .variable: return true
        default: return false
        }
    }
}

/// What the witness reads from an authored Int initializer.
enum OrderedIntSourceComponent {
    case variable(root: String, initialization: VariableInitialization)
}

/// The order of explicit suspensions in one authored sequential process.
private final class OrderedIntProcessAwaits: SyntaxVisitor {
    var names: [String] = []
    var hasUnsupportedCall = false

    override func visit(_ node: AwaitExprSyntax) -> SyntaxVisitorContinueKind {
        guard let call = node.expression.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else {
            hasUnsupportedCall = true
            return .skipChildren
        }
        let reference: DeclReferenceExprSyntax?
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" {
            reference = member.declName
        } else {
            reference = call.calledExpression.as(DeclReferenceExprSyntax.self)
        }
        guard let reference, reference.argumentNames == nil else {
            hasUnsupportedCall = true
            return .skipChildren
        }
        names.append(reference.baseName.sourceIdentifierName)
        return .skipChildren
    }
}
