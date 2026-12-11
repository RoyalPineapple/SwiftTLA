import SwiftCompilerPlugin
import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// A user's model macro whose plugin links the user's library module (design A).
///
/// It type-checks every `static func <name>(_ state: State) -> Bool` invariant of the model with
/// the MEANING of declarations that live in another Swift module: library signatures and shared
/// type fields and cases. It then emits the typing facts it derived, the TLA+ modules (the model's
/// and each library's, reachable definitions only), and a checker table that calls the authored
/// bodies. The pass is a pure function of the declaration and the linked declarations.
public struct AppModelMacro: MemberMacro {
    public static func expansion(
        of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax], in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let modelName = declaration.as(EnumDeclSyntax.self)?.name.text else { return [] }
        var checker = Checker(stateFields: stateFields(of: declaration))
        var invariants: [(name: String, tla: String)] = []
        for function in declaration.memberBlock.members.compactMap({ $0.decl.as(FunctionDeclSyntax.self) }) {
            guard function.signature.returnClause?.type.trimmedDescription == "Bool",
                  function.signature.parameterClause.parameters.first?.type.trimmedDescription == "State",
                  let expression = function.body?.statements.first?.item.as(ExprSyntax.self) else { continue }
            do {
                let type = try checker.type(of: expression)
                guard type == "Bool" else { throw TypeError(node: Syntax(expression), "an invariant is Bool, not \(type)") }
                invariants.append((function.name.text, Renderer.render(expression)))
            } catch let error as TypeError {
                context.diagnose(Diagnostic(node: error.node, message: Message(error.text)))
                return []
            }
        }
        let modules = Renderer.modules(model: modelName, variables: checker.stateFields.map(\.name),
            invariants: invariants, reachable: checker.reachable)
        let facts = ArrayExprSyntax(expressions: checker.facts.map { ExprSyntax(StringLiteralExprSyntax(content: $0)) })
        let tla = ArrayExprSyntax(expressions: modules.map { ExprSyntax(StringLiteralExprSyntax(content: $0)) })
        let table = invariants.map { "(\(StringLiteralExprSyntax(content: $0.name)), \($0.name))" }.joined(separator: ", ")
        return [
            "static let typeFacts: [String] = \(facts)",
            "static let tlaModules: [String] = \(tla)",
            "static var invariants: [(name: String, holds: (State) -> Bool)] { [\(raw: table)] }",
        ]
    }

    private static func stateFields(of declaration: some DeclGroupSyntax) -> [(name: String, type: String)] {
        declaration.memberBlock.members.compactMap { $0.decl.as(StructDeclSyntax.self) }
            .filter { $0.name.text == "State" }
            .flatMap { $0.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) } }
            .flatMap { $0.bindings.compactMap { binding in
                guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                      let type = binding.typeAnnotation?.type.trimmedDescription else { return nil }
                return (name, type)
            } }
    }
}

struct TypeError: Error {
    let node: Syntax
    let text: String
    init(node: Syntax, _ text: String) { self.node = node; self.text = text }
}

struct Message: DiagnosticMessage {
    let message: String
    init(_ message: String) { self.message = message }
    var diagnosticID: MessageID { MessageID(domain: "AppModel", id: "type") }
    var severity: DiagnosticSeverity { .error }
}

/// A tiny type checker: State fields come from the model's own syntax; everything else from the
/// linked declarations. Operators arrive unfolded, so it splits on precedence itself.
struct Checker {
    let stateFields: [(name: String, type: String)]
    var facts: [String] = []
    var reachable: [String] = []
    var locals: [String: String] = [:]

    init(stateFields: [(name: String, type: String)]) { self.stateFields = stateFields }

    private static let precedence: [[String]] = [["||"], ["&&"], ["==", "!=", "<", "<=", ">", ">="], ["+", "-"], ["*"]]

    mutating func type(of expression: ExprSyntax) throws -> String {
        let type = try infer(expression)
        facts.append("\(expression.trimmedDescription) : \(type)")
        return type
    }

    private mutating func infer(_ expression: ExprSyntax) throws -> String {
        if expression.is(IntegerLiteralExprSyntax.self) { return "Int" }
        if expression.is(BooleanLiteralExprSyntax.self) { return "Bool" }
        if let tuple = expression.as(TupleExprSyntax.self), tuple.elements.count == 1, let inner = tuple.elements.first {
            return try type(of: inner.expression)
        }
        if let reference = expression.as(DeclReferenceExprSyntax.self), let local = locals[reference.baseName.text] {
            return local
        }
        if let sequence = expression.as(SequenceExprSyntax.self) { return try binary(Array(sequence.elements), at: expression) }
        if let member = expression.as(MemberAccessExprSyntax.self) { return try memberType(member) }
        if let call = expression.as(FunctionCallExprSyntax.self) { return try callType(call) }
        throw TypeError(node: Syntax(expression), "unsupported expression in this probe")
    }

    private mutating func binary(_ items: [ExprSyntax], at node: ExprSyntax) throws -> String {
        for level in Self.precedence {
            guard let index = items.indices.reversed().first(where: {
                items[$0].as(BinaryOperatorExprSyntax.self).map { level.contains($0.operator.text) } ?? false
            }) else { continue }
            let operation = items[index].as(BinaryOperatorExprSyntax.self)!.operator.text
            let left = try operand(Array(items[..<index]))
            let right = try operand(Array(items[(index + 1)...]))
            guard left == right else {
                throw TypeError(node: Syntax(node), "'\(operation)' compares \(left) with \(right)")
            }
            if ["+", "-", "*"].contains(operation) { return left }
            return "Bool"
        }
        throw TypeError(node: Syntax(node), "no operator")
    }

    private mutating func operand(_ items: [ExprSyntax]) throws -> String {
        items.count == 1 ? try type(of: items[0]) : try binary(items, at: items[0])
    }

    private mutating func memberType(_ member: MemberAccessExprSyntax) throws -> String {
        let name = member.declName.baseName.text
        if let base = member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text {
            if base == "state" {
                guard let field = stateFields.first(where: { $0.name == name }) else {
                    throw TypeError(node: Syntax(member), "State has no field '\(name)'")
                }
                return field.type
            }
            if let enumeration = LinkedDeclarations.enumerations[base] {
                guard enumeration.cases.contains(where: { $0.name == name }) else {
                    throw TypeError(node: Syntax(member), "\(base) has no case '\(name)'")
                }
                if !reachable.contains(base) { reachable.append(base) }
                return base
            }
        }
        guard let base = member.base else { throw TypeError(node: Syntax(member), "implicit member") }
        let baseType = try type(of: base)
        guard let record = LinkedDeclarations.records[baseType] else {
            throw TypeError(node: Syntax(member), "\(baseType) is not a record visible to this model")
        }
        guard let field = record.fields.first(where: { $0.name == name }) else {
            throw TypeError(node: Syntax(member), "\(baseType) has no field '\(name)'")
        }
        return field.type
    }

    private mutating func callType(_ call: FunctionCallExprSyntax) throws -> String {
        let callee = call.calledExpression.trimmedDescription
        guard let function = LinkedDeclarations.functions[callee] else {
            throw TypeError(node: Syntax(call), "\(callee) is not a linked library function")
        }
        guard function.parameters.count == call.arguments.count else {
            throw TypeError(node: Syntax(call), "\(callee) takes \(function.parameters.count) arguments")
        }
        for (argument, parameter) in zip(call.arguments, function.parameters) {
            let actual = try type(of: argument.expression)
            guard actual == parameter.type else {
                throw TypeError(node: Syntax(argument), "\(callee) expects \(parameter.type) for '\(parameter.label)', got \(actual)")
            }
        }
        if !reachable.contains(callee) { reachable.append(callee) }
        return function.result
    }
}

/// A tiny TLA+ renderer for the probe's expression subset.
enum Renderer {
    static func render(_ expression: ExprSyntax) -> String {
        if let sequence = expression.as(SequenceExprSyntax.self) {
            return sequence.elements.map { element in
                guard let operation = element.as(BinaryOperatorExprSyntax.self)?.operator.text else { return render(element) }
                return ["&&": "/\\", "||": "\\/", "==": "=", "!=": "#", "<=": "<=", ">=": ">="][operation] ?? operation
            }.joined(separator: " ")
        }
        if let tuple = expression.as(TupleExprSyntax.self), let inner = tuple.elements.first, tuple.elements.count == 1 {
            return "(" + render(inner.expression) + ")"
        }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            let name = member.declName.baseName.text
            if let base = member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text {
                if base == "state" { return name }
                if let enumeration = LinkedDeclarations.enumerations[base],
                   let match = enumeration.cases.first(where: { $0.name == name }) { return "\"\(match.raw)\"" }
            }
            if let base = member.base { return render(base) + "." + name }
        }
        if let call = expression.as(FunctionCallExprSyntax.self) {
            // `items.reduce(0, +)` is the probe's one fold shape.
            if let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "reduce",
               let base = member.base, call.arguments.count == 2, let first = call.arguments.first {
                return "FoldSeq(LAMBDA x, acc: x + acc, \(render(first.expression)), \(render(base)))"
            }
            let name = LinkedDeclarations.functions[call.calledExpression.trimmedDescription]?.name
                ?? call.calledExpression.trimmedDescription
            return name + "(" + call.arguments.map { render($0.expression) }.joined(separator: ", ") + ")"
        }
        return expression.trimmedDescription
    }

    static func modules(model: String, variables: [String], invariants: [(name: String, tla: String)],
                        reachable: [String]) -> [String] {
        let functions = reachable.compactMap { LinkedDeclarations.functions[$0] }
        let libraries = functions.map(\.library).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        var lines = ["---- MODULE \(model) ----", "EXTENDS " + (["Integers", "Sequences"] + libraries).joined(separator: ", "),
                     "VARIABLES " + variables.joined(separator: ", ")]
        for name in reachable {
            if let enumeration = LinkedDeclarations.enumerations[name] {
                lines.append("\(name) == {" + enumeration.cases.map { "\"\($0.raw)\"" }.joined(separator: ", ") + "}")
            }
        }
        lines += invariants.map { "\($0.name) == \($0.tla)" }
        lines.append("====")
        var output = [lines.joined(separator: "\n")]
        for library in libraries {
            var module = ["---- MODULE \(library) ----", "EXTENDS Integers, Sequences, SequencesExt"]
            for function in functions where function.library == library {
                module.append("\(function.name)(" + function.parameters.map(\.label).joined(separator: ", ") + ") == "
                    + render(function.body))
            }
            module.append("====")
            output.append(module.joined(separator: "\n"))
        }
        return output
    }
}

@main
struct AppModelPluginMain: CompilerPlugin {
    let providingMacros: [Macro.Type] = [AppModelMacro.self]
}
