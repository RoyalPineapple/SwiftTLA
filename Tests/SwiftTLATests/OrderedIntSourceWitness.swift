import Foundation
import SwiftParser
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftTLACompilerSupport
@testable import SwiftTLA
@testable import SwiftTLANativeCompiler

/// An independent reading of straight-line Int algorithms and Int initializers in authored `#spec` syntax.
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
        let declaration = file.statements.lazy.compactMap { item -> MemberBlockItemListSyntax? in
            if let model = item.item.as(EnumDeclSyntax.self), model.name.text == name { return model.memberBlock.members }
            if let model = item.item.as(StructDeclSyntax.self), model.name.text == name { return model.memberBlock.members }
            return nil
        }.first
        guard let members = declaration,
              let specification = try ModelSpecificationSyntax.find(in: members, defaultName: name) else {
            throw SourceParseDiagnostic(message: "No #spec in \(name).", source: file)
        }
        let parsed = try CompiledModel(source: source, declarationNamed: name).parsedSpecification
        let metadata = try SourceDeclarationTypes.metadata(in: members, actionNamespace: specification.header?.actions)
        try verify(specification.closure, parsed: parsed, enums: metadata.enums, sourceTypes: metadata,
            authoredState: specification.header?.state.flatMap { metadata.structs[$0] }, header: specification.header)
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
        let ints = Set(fields.filter { ["Int", "Swift.Int"].contains($0.type) }.map(\.name))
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
                              type: CompiledValueType = .int) -> StateExpr? {
        if type == .int, let scalar = initializerValue(syntax, root: root) { return scalar.value }
        if let group = syntax.as(TupleExprSyntax.self), group.elements.count == 1,
           let element = group.elements.first { return value(element.expression, root: root, type: type) }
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
            return value(expression, root: root)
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
        return split.1 == "+" ? .add(lhs, rhs) : nil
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
