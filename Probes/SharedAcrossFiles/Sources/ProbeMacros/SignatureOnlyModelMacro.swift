import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// Option 1 without linking: a model macro that does NOT link the library module.
///
/// It sees `Tally.total(state.items)` as syntax only. The best it can do is GUESS the call's
/// signature from how the result is used (here: compared with a State field of known type), then
/// emit a typed assertion `let _: (Args) -> Result = Tally.total` so that Swift checks the guess
/// against the real declaration. When the use does not pin the type, it cannot continue.
public struct SignatureOnlyModelMacro: MemberMacro {
    public static func expansion(
        of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo protocols: [TypeSyntax], in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        // The model's own State fields are visible: they are in this declaration.
        var fields: [String: String] = [:]
        for member in declaration.memberBlock.members {
            guard let state = member.decl.as(StructDeclSyntax.self), state.name.text == "State" else { continue }
            for field in state.memberBlock.members.compactMap({ $0.decl.as(VariableDeclSyntax.self) }) {
                for binding in field.bindings {
                    if let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
                       let type = binding.typeAnnotation?.type.trimmedDescription { fields[name] = type }
                }
            }
        }
        var output: [DeclSyntax] = []
        for member in declaration.memberBlock.members {
            guard let function = member.decl.as(FunctionDeclSyntax.self), function.name.text == "invariant",
                  let body = function.body, body.statements.count == 1,
                  let expression = body.statements.first?.item.as(ExprSyntax.self) else { continue }
            guard let (call, other) = comparison(in: expression) else {
                context.diagnose(Diagnostic(node: expression, message: ProbeMessage(
                    "cannot infer the type of a call into another file: its declaration is not visible to this macro")))
                continue
            }
            let argumentTypes = call.arguments.map { argument -> String in
                guard let field = stateField(argument.expression) else { return "_" }
                return fields[field] ?? "_"
            }
            guard let result = stateField(other).flatMap({ fields[$0] }), !argumentTypes.contains("_") else {
                context.diagnose(Diagnostic(node: call, message: ProbeMessage(
                    "cannot infer the signature of \(call.calledExpression.trimmedDescription): the use does not pin its types")))
                continue
            }
            let callee = call.calledExpression.trimmedDescription
            let assertion = "_signature_" + callee.split(separator: ".").joined(separator: "_")
            output.append("static var \(raw: assertion): (\(raw: argumentTypes.joined(separator: ", "))) -> \(raw: result) { \(raw: callee) }")
            output.append("static let guessedSignature: String = \(StringLiteralExprSyntax(content: "\(callee): (\(argumentTypes.joined(separator: ", "))) -> \(result)"))")
            output.append("static func checkedInvariant(_ state: State) -> Bool { \(expression.trimmed) }")
        }
        return output
    }

    private static func comparison(in expression: ExprSyntax) -> (FunctionCallExprSyntax, ExprSyntax)? {
        guard let sequence = expression.as(SequenceExprSyntax.self), sequence.elements.count == 3 else { return nil }
        let items = Array(sequence.elements)
        if let call = items[0].as(FunctionCallExprSyntax.self) { return (call, items[2]) }
        if let call = items[2].as(FunctionCallExprSyntax.self) { return (call, items[0]) }
        return nil
    }

    private static func stateField(_ expression: ExprSyntax) -> String? {
        guard let member = expression.as(MemberAccessExprSyntax.self),
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "state" else { return nil }
        return member.declName.baseName.text
    }
}

struct ProbeMessage: DiagnosticMessage {
    let message: String
    init(_ message: String) { self.message = message }
    var diagnosticID: MessageID { MessageID(domain: "Probe", id: "probe") }
    var severity: DiagnosticSeverity { .error }
}
