import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLACompilerSupport
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// An independent reading of Int initializers and ordered writes in authored models.
///
/// Tests compare the syntax parser's specification with this hand-written reading. It is a witness, not part of
/// the compiler: no product build runs it.
enum OrderedIntSourceWitness {
    private typealias Component = OrderedIntSourceComponent

    // Compare the same algorithm body for a binding-inferred name and an inline literal name.
    private static func algorithm(in item: CodeBlockItemSyntax)
        -> (name: String, call: FunctionCallExprSyntax)? {
        if var call = item.item.as(FunctionCallExprSyntax.self),
           call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "Algorithm",
           let first = call.arguments.first, first.label == nil,
           let name = first.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue, !name.isEmpty {
            call.arguments = LabeledExprListSyntax(call.arguments.dropFirst())
            return (name, call)
        }
        guard let variable = item.item.as(VariableDeclSyntax.self), variable.bindingSpecifier.text == "let",
              variable.bindings.count == 1, let binding = variable.bindings.first,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
              let call = binding.initializer?.value.as(FunctionCallExprSyntax.self),
              call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "Algorithm"
        else { return nil }
        return (name, call)
    }

    /// Compares the parser's reading of one model in a source file with this witness.
    static func verify(source: String, declarationNamed name: String) throws {
        let file = Parser.parse(source: source)
        let declaration = file.statements.lazy.compactMap { item -> (any DeclGroupSyntax)? in
            if let model = item.item.as(EnumDeclSyntax.self), model.name.text == name { return model }
            if let model = item.item.as(StructDeclSyntax.self), model.name.text == name { return model }
            return nil
        }.first
        guard let declaration else { throw SourceParseDiagnostic(message: "No model named \(name).", source: file) }
        let members = declaration.memberBlock.members
        if let specification = try ModelSpecificationSyntax.find(in: members, defaultName: name) {
            let parsed = try CompiledModel(fixtureSource: source, declarationNamed: name).parsedSpecification
            let metadata = try SourceDeclarationTypes.metadata(in: members, actionNamespace: specification.header?.actions)
            try verify(specification.closure, parsed: parsed, enums: metadata.enums, sourceTypes: metadata,
                authoredState: specification.header?.state.flatMap { metadata.structs[$0] }, header: specification.header)
        } else if let model = declaration.as(StructDeclSyntax.self) {
            let parsed = try CompiledModel(source: source, declarationNamed: name).parsedSpecification
            try verifyStruct(model, parsed: parsed)
        } else {
            throw SourceParseDiagnostic(message: "No #spec in \(name).", source: file)
        }
    }

    /// Reads the struct's Int initializers, turns and branch layout directly from Swift syntax.
    /// Guards and fields other than Int and the process's Int arrays are outside the comparison.
    static func verifyStruct(_ model: StructDeclSyntax, parsed: TLASpec) throws {
        let members = model.memberBlock.members.map(\.decl)
        let fields = members.compactMap { member -> (name: String, state: Bool, type: String?, initial: ExprSyntax?)? in
            guard let property = member.as(VariableDeclSyntax.self),
                  !property.modifiers.contains(where: { ["static", "class"].contains($0.name.text) }),
                  property.bindings.count == 1, let binding = property.bindings.first, binding.accessorBlock == nil,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName else { return nil }
            let initial = binding.initializer?.value
            let type = binding.typeAnnotation?.type.tokens(viewMode: .sourceAccurate).map(\.text).joined()
                ?? (initial.flatMap(integer) == nil ? nil : "Int")
            return (name, property.bindingSpecifier.text == "var", type, initial)
        }
        let state = fields.filter { $0.state }
        let inputs = fields.filter { !$0.state }
        let variables = parsed.variables.filter { $0.origin == .source }
        guard state.map({ $0.name }) == variables.map(\.name) else { throw structMismatch("variables.authoredFields") }
        let methods = members.compactMap { $0.as(FunctionDeclSyntax.self) }
        let processes = methods.filter { structAttribute("Process", in: $0.attributes) != nil }
        guard processes.count <= 1, !processes.isEmpty || parsed.sourceAlgorithms.isEmpty else {
            throw structMismatch("algorithms.authoredProcess")
        }
        var parameters: [String: ParameterReference] = [:]
        if !processes.isEmpty {
            let references = parsed.parameters.map(\.reference)
            let inputNames = inputs.map { $0.name }
            guard Set(inputNames).count == inputNames.count, inputNames == references.map(\.name) else {
                throw structMismatch("variables.authoredInputs")
            }
            parameters = Dictionary(uniqueKeysWithValues: zip(inputNames, references))
        }
        let explicitInitializer = processes.isEmpty ? nil : try readStructInitializers(members)
        if let explicitInitializer {
            for input in inputs {
                guard explicitInitializer[input.name]?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == input.name else {
                    throw structMismatch("variables.authoredInputs")
                }
            }
        }
        let initializerWrites = explicitInitializer ?? [:]
        let scalarTypes = ["Int", "Swift.Int"]
        let arrayTypes = ["[Int]", "[Swift.Int]"]
        var initialScope = StructScope()
        initialScope.parameters = parameters
        initialScope.ints = Set(inputs.filter { scalarTypes.contains($0.type ?? "") }.map { $0.name })
        if !processes.isEmpty {
            initialScope.arrays = Set(inputs.filter { arrayTypes.contains($0.type ?? "") }.map { $0.name })
        }
        for (field, variable) in zip(state, variables) {
            let scalar = scalarTypes.contains(field.type ?? "")
            let array = !processes.isEmpty && arrayTypes.contains(field.type ?? "")
            guard scalar || array else { continue }
            let initializerWrite = initializerWrites[field.name]
            guard field.initial == nil || initializerWrite == nil,
                  let initial = field.initial ?? initializerWrite,
                  let expected = scalar ? initialScope.read(initial) : initialScope.readArray(initial) else {
                throw structMismatch("variables.\(field.name).authoredInitializer")
            }
            let path = scalar ? "variables.authoredIntInitializers" : "variables.authoredArrayInitializers"
            try verifyInitializers([.variable(root: field.name, initialization: expressionInitializer(expected))],
                actual: [(variable.name, variable.initialization)], path: path)
            if scalar { initialScope.ints.insert(field.name) }
            if array { initialScope.arrays.insert(field.name) }
        }

        let scope = StructScope(
            fields: Set(state.map { $0.name }),
            ints: Set(fields.filter { scalarTypes.contains($0.type ?? "") }.map { $0.name }),
            arrays: Set(fields.filter { arrayTypes.contains($0.type ?? "") }.map { $0.name }), parameters: parameters)
        if let process = processes.first {
            try verifyProcess(process, methods: methods, parsed: parsed, scope: scope)
        }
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

    private static func verifyProcess(
        _ declaration: FunctionDeclSyntax,
        methods: [FunctionDeclSyntax],
        parsed: TLASpec,
        scope: StructScope
    ) throws {
        guard let marker = structAttribute("Process", in: declaration.attributes), let body = declaration.body,
              declaration.signature.parameterClause.parameters.isEmpty else { throw structMismatch("algorithms.authoredProcess") }
        let name: String
        if let arguments = marker.arguments?.as(LabeledExprListSyntax.self), !arguments.isEmpty {
            guard arguments.count == 1, let first = arguments.first, first.label == nil,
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
        guard parsed.sourceAlgorithms.count == 1, let actual = parsed.sourceAlgorithms.first?.model, actual.name == name,
              actual.processes.isEmpty, actual.procedures.isEmpty, parsed.sourceAtomicSteps.isEmpty,
              actual.sequentialSteps.map(\.label.name) == turns.map({ $0.label }) else {
            throw structMismatch("\(location).authoredLabels")
        }
        for ((label, turn), step) in zip(turns, actual.sequentialSteps) {
            guard let source = turn.body?.statements, step.loopCondition == nil else {
                throw structMismatch("actions.\(label).authoredSyntax")
            }
            let statements = step.statements[...]
            let resultType = turn.signature.returnClause?.type.trimmedDescription ?? "Void"
            let matches: Bool
            if ["Void", "()"].contains(resultType) {
                matches = statements.last.map(isProcessContinuation) == true
                    && matchStructBody(Array(source)[...], statements.dropLast(), scope: scope, processLabel: label)
            } else if ["Bool", "Bool?", "Progress<Bool>", "Progress<Void>"].contains(resultType) {
                if source.count == 1, let item = source.first, let value = expression(in: item), !value.is(IfExprSyntax.self),
                   statements.count == 1, let statement = statements.first {
                    matches = matchProcessReturn(value, statement, scope: scope, label: label)
                } else {
                    matches = matchStructBody(Array(source)[...], statements, scope: scope, processLabel: label)
                }
            } else {
                matches = false
            }
            guard matches else { throw structMismatch("actions.\(label).authoredSyntax") }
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
                return .tupleLiteral([])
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
        scope: StructScope,
        processLabel: String? = nil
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
                    body[...], scope: nested, processLabel: processLabel) && actual.isEmpty
            }
            if let processLabel, let returned = item.item.as(ReturnStmtSyntax.self), let value = returned.expression {
                return index == source.indices.last && actual.isEmpty
                    && matchProcessReturn(value, statement, scope: scope, label: processLabel)
            }
            guard let expression = expression(in: item) else { return false }
            if let branch = expression.as(IfExprSyntax.self) {
                guard matchStructBranch(branch, statement, scope: scope, processLabel: processLabel) else { return false }
            } else if let call = expression.as(FunctionCallExprSyntax.self),
                      call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "require" {
                guard case .when = statement else { return false }
            } else {
                guard matchStructWrite(expression, statement, scope: scope, checksArrays: processLabel != nil) else { return false }
            }
        }
        return actual.isEmpty
    }

    private static func matchStructBranch(
        _ branch: IfExprSyntax,
        _ actual: AlgorithmStatementModel,
        scope: StructScope,
        processLabel: String?
    ) -> Bool {
        guard case .ifElse(_, let yes, let no) = actual,
              matchStructBody(Array(branch.body.statements)[...], yes[...], scope: scope, processLabel: processLabel) else { return false }
        switch branch.elseBody {
        case .codeBlock(let fallback)?:
            return matchStructBody(Array(fallback.statements)[...], no[...], scope: scope, processLabel: processLabel)
        case .ifExpr(let next)?:
            return no.count == 1 && matchStructBranch(next, no[0], scope: scope, processLabel: processLabel)
        case nil: return no.isEmpty
        }
    }

    private static func isProcessContinuation(_ statement: AlgorithmStatementModel) -> Bool {
        switch statement {
        case .goto, .stop: true
        default: false
        }
    }

    private static func matchProcessReturn(_ source: ExprSyntax, _ actual: AlgorithmStatementModel, scope: StructScope, label: String) -> Bool {
        if source.is(NilLiteralExprSyntax.self) { return isProcessContinuation(actual) }
        if let member = source.as(MemberAccessExprSyntax.self), member.base == nil, member.declName.argumentNames == nil {
            if member.declName.baseName.text == "none" { return isProcessContinuation(actual) }
            if member.declName.baseName.text == "pending", case .goto(let target) = actual { return target.name == label }
        }
        let result: ExprSyntax
        if let call = source.as(FunctionCallExprSyntax.self), let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           member.base == nil, member.declName.argumentNames == nil, call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
           ["completed", "some"].contains(member.declName.baseName.text) {
            if call.arguments.isEmpty && member.declName.baseName.text == "completed" { return isProcessContinuation(actual) }
            guard call.arguments.count == 1, let argument = call.arguments.first, argument.label == nil else { return false }
            result = argument.expression
        } else {
            result = source
        }
        guard let predicate = readProcessBoolean(result, scope: scope), case .ifElse(let condition, let yes, let no) = actual,
              yes.count == 1, no.count == 1, isProcessContinuation(yes[0]), isProcessContinuation(no[0]) else { return false }
        return predicate == condition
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
        guard case .set(let target, let value) = actual, scope.fields.contains(target.root) else { return false }
        if checksArrays, case .element(.root(let root), let position) = target,
           let assignment = structAssignment(source), assignment.operation == "=",
           let subscriptCall = assignment.left.as(SubscriptCallExprSyntax.self), scope.arrayName(subscriptCall.calledExpression) == root {
            return scope.position(subscriptCall.arguments) == position && scope.read(assignment.right) == value
        }
        guard case .root(let target) = target else { return false }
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

    static func verify(_ syntax: ClosureExprSyntax, parsed: TLASpec, enums: [SourceEnum],
                       sourceTypes: SourceTypeMetadata? = nil, authoredState: StructDeclSyntax? = nil, header: SpecTypeHeader? = nil) throws {
        let primitiveNames = ["Int", "Swift", "SwiftTLA", "Expr"]
        let unshadowed = !primitiveNames.contains { name in
            enums.contains { $0.typeName == name }
                || sourceTypes?.structs[name] != nil || sourceTypes?.aliases[name] != nil
        }
        let fields = try authoredState.map { try AuthoredStateField.read($0) } ?? []
        let actual = parsed.variables
        guard actual.prefix(fields.count).map(\.name) == fields.map(\.name) else {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "variables.authoredFields", expected: "all authored state fields in declaration order",
                actual: "the compiled field names or order differ", nextSafeAction: "Report this state registration failure.")
        }
        if unshadowed {
            let inputs = try initialInputs(in: syntax, header: header)
            var visibleInts: Set<String> = []
            for (field, variable) in zip(fields, actual) where ["Int", "Swift.Int"].contains(field.type) {
                let input = inputs[field.name]
                let expected = input.flatMap {
                    readInitializer($0, state: header?.state) { visibleInts.contains($0) }
                } ?? (input == nil ? field.fixedInitial.flatMap {
                    initializerValue($0, root: { _ in nil }).map { expressionInitializer($0.value) }
                } : nil)
                if let expected {
                    try verifyInitializers([.variable(root: field.name, initialization: expected)],
                        actual: [(variable.name, variable.initialization)], path: "variables.authoredIntInitializers")
                }
                visibleInts.insert(field.name)
            }
        }
        let stateReceiver = try header?.stateReceiver(in: syntax)
        let ints = Set(fields.filter { ["Int", "Swift.Int"].contains($0.type) }.map { $0.name })
        for item in syntax.statements {
            guard let (name, call) = algorithm(in: item) else { continue }
            let matches = parsed.sourceAlgorithms.filter { $0.model.name == name }
            guard unshadowed, let receiver = stateReceiver,
                  let witness = components(of: call, receiver: receiver, action: header?.actions, enums: enums),
                  witness.fields.isSubset(of: ints) else { continue }
            let expected = witness.steps
            guard matches.count == 1, matches[0].model.matchesOrderedIntSource(expected) else {
                throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape,
                    stage: .validation, path: "algorithms.\(name).authoredSyntax",
                    expected: "the Int initializers and ordered Do assignments in the authored #spec",
                    actual: "the parsed source model changes an initial value, label, target, read, or addition",
                    nextSafeAction: "Report this #spec syntax-to-source-model translation failure.")
            }
        }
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
                nextSafeAction: "Report this #spec initialization translation failure.")
        }
    }

    private enum InitialInput {
        case value(ExprSyntax), domain(ExprSyntax)
    }

    private static func initialInputs(in syntax: ClosureExprSyntax, header: SpecTypeHeader?) throws
        -> [String: InitialInput] {
        let scoped = try header?.scopedFields(in: syntax)
        let arguments = scoped?.arguments ?? header?.domains?.as(FunctionCallExprSyntax.self)?.arguments ?? []
        var result: [String: InitialInput] = [:]
        for argument in arguments {
            guard let field = argument.label?.sourceIdentifierName else { continue }
            if let call = argument.expression.as(FunctionCallExprSyntax.self),
               let method = call.calledExpression.as(MemberAccessExprSyntax.self), method.base == nil,
               call.arguments.count == 1, let inner = call.arguments.first, inner.label == nil,
               call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty {
                switch method.declName.baseName.sourceIdentifierName {
                case "value": result[field] = .value(inner.expression)
                case "oneOf": result[field] = .domain(inner.expression)
                default: break
                }
            } else if scoped == nil {
                result[field] = .domain(argument.expression)
            }
        }
        return result
    }

    private static func expressionInitializer(_ value: StateExpr) -> VariableInitialization {
        if case .value(let literal) = value { return .value(literal) }
        return .expression(value)
    }

    private static func readInitializer(_ input: InitialInput, state: String?,
                                        isAvailable: (String) -> Bool) -> VariableInitialization? {
        func root(_ expression: ExprSyntax) -> String? {
            guard let call = expression.as(FunctionCallExprSyntax.self), call.arguments.count == 1,
                  call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
                  let method = call.calledExpression.as(MemberAccessExprSyntax.self),
                  method.declName.baseName.sourceIdentifierName == "initial",
                  method.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == state,
                  let arg = call.arguments.first, arg.label == nil,
                  let path = arg.expression.as(KeyPathExprSyntax.self),
                  path.root == nil, path.components.count == 1,
                  let field = path.components.first?.component.as(KeyPathPropertyComponentSyntax.self),
                  field.genericArgumentClause == nil, field.declName.argumentNames == nil else { return nil }
            let name = field.declName.baseName.sourceIdentifierName
            return isAvailable(name) ? name : nil
        }
        switch input {
        case .value(let expression):
            return initializerValue(expression, root: root).map { expressionInitializer($0.value) }
        case .domain(let expression):
            return value(expression, root: root, type: .set(.int)).map(VariableInitialization.memberOf)
        }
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

    private static func components(of call: FunctionCallExprSyntax, receiver: String, action: String?, enums: [SourceEnum])
        -> (steps: [Component], fields: Set<String>)? {
        guard call.arguments.allSatisfy({ $0.label?.text == "label" }), let body = call.trailingClosure,
              body.signature == nil, !body.statements.isEmpty else { return nil }
        var fields = Set<String>()
        func root(_ expression: ExprSyntax) -> String? {
            guard let member = expression.as(MemberAccessExprSyntax.self),
                  member.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == receiver else { return nil }
            let name = member.declName.baseName.sourceIdentifierName
            fields.insert(name)
            return name
        }
        var result: [Component] = []
        for item in body.statements {
            guard let step = item.item.as(FunctionCallExprSyntax.self),
                  step.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "Do",
                  step.arguments.first?.label == nil, let label = step.arguments.first?.expression.as(MemberAccessExprSyntax.self),
                  let statements = step.trailingClosure, step.additionalTrailingClosures.isEmpty else { return nil }
            let owner = label.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName
            guard let owner = label.base == nil ? action : owner else { return nil }
            let member = label.declName.baseName.sourceIdentifierName
            guard case .string(let identity) = enums.first(where: { $0.typeName == owner })?.value(named: member) else { return nil }
            var writes: [(root: String, value: StateExpr)] = []
            if StateCopySyntax.matches(step) {
                guard step.arguments.map({ $0.label?.text }) == [nil, "in"],
                      let copies = try? StateCopySyntax.fields(in: step) else { return nil }
                for copy in copies {
                    let target = copy.target.sourceIdentifierName
                    fields.insert(target)
                    let rhs: StateExpr
                    switch copy.source {
                    case .integer(let value): rhs = .value(.int(value))
                    case .field(let token):
                        fields.insert(token.sourceIdentifierName)
                        rhs = .variable(token.sourceIdentifierName)
                    }
                    writes.append((target, copy.adds ? .add(.variable(target), rhs) : rhs))
                }
            } else {
                guard step.arguments.count == 1, statements.signature == nil else { return nil }
                for statement in statements.statements {
                    let target: String
                    let rhs: StateExpr
                    if let invocation = statement.item.as(FunctionCallExprSyntax.self),
                       invocation.trailingClosure == nil, invocation.additionalTrailingClosures.isEmpty {
                        let args = Array(invocation.arguments)
                        if let setter = invocation.calledExpression.as(MemberAccessExprSyntax.self),
                           setter.declName.baseName.sourceIdentifierName == "set", let base = setter.base, let field = root(base),
                           args.count == 1, args[0].label == nil, let expression = value(args[0].expression, root: root) {
                            (target, rhs) = (field, expression)
                        } else if invocation.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "Assign",
                                  args.count == 2, args[0].label == nil, args[1].label?.text == "to",
                                  let field = root(args[0].expression), let expression = value(args[1].expression, root: root) {
                            (target, rhs) = (field, expression)
                        } else { return nil }
                    } else if let sequence = statement.item.as(SequenceExprSyntax.self) {
                        let parts = Array(sequence.elements)
                        guard parts.count >= 3, parts[1].as(BinaryOperatorExprSyntax.self)?.operator.text == "+=",
                              let field = root(parts[0]) else { return nil }
                        let tail = parts.count == 3 ? parts[2] : ExprSyntax(SequenceExprSyntax(elements: ExprListSyntax(parts.dropFirst(2))))
                        guard let expression = value(tail, root: root) else { return nil }
                        (target, rhs) = (field, .add(.variable(field), expression))
                    } else { return nil }
                    writes.append((target, rhs))
                }
            }
            result.append(.step(label: identity, assignments: writes))
        }
        return (result, fields)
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

/// What the witness reads from authored syntax for a straight-line Int algorithm.
enum OrderedIntSourceComponent {
    case variable(root: String, initialization: VariableInitialization)
    case step(label: String, assignments: [(root: String, value: StateExpr)])
}

extension AlgorithmModel {
    func matchesOrderedIntSource(_ expected: [OrderedIntSourceComponent]) -> Bool {
        guard components.count == expected.count else { return false }
        for (source, actual) in zip(expected, components) {
            switch (source, actual) {
            case (.variable(let root, let initialization), .shared(let state)):
                guard state.root == root, state.initialization == initialization else { return false }
                if case .value = initialization {
                    guard state.swiftTypeName == "Int" else { return false }
                } else {
                    guard state.swiftTypeName == nil || state.swiftTypeName == "Int" else { return false }
                }
            case (.step(let label, let assignments), .step(let step)):
                guard step.label.name == label, step.loopCondition == nil,
                      step.statements.count == assignments.count else { return false }
                for (source, actual) in zip(assignments, step.statements) {
                    guard case .set(.root(let root), let value) = actual,
                          root == source.root, value == source.value else { return false }
                }
            default: return false
            }
        }
        return true
    }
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
