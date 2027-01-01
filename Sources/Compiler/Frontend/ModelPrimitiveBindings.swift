import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport
import enum SwiftTLAGateCore.Gate

enum ModelPrimitive: String {
    /// The model words are macros. The reader sees `#when(c)` as a call whose callee is named `#when`
    /// (`ThrowingActionSyntax` writes it so), a name no Swift declaration can take.
    case when = "#when", oneOf = "#oneOf", anyOf = "#anyOf", choose = "#choose"
    case assert
    case progress = "Progress"
    case fairnessRule = "FairnessRule"

    var module: String { self == .assert ? "Swift" : "SwiftTLA" }

    var qualifiedName: String { "\(module).\(rawValue)" }

    /// A model word cannot be shadowed, so it has no qualified spelling.
    var isWord: Bool { rawValue.hasPrefix("#") }

    func call(in expression: ExprSyntax) -> Reference? {
        if let reference = expression.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil,
           reference.baseName.text == rawValue || reference.baseName.sourceIdentifierName == rawValue {
            return Reference(primitive: self, qualified: false)
        }
        guard !isWord, let member = expression.as(MemberAccessExprSyntax.self), member.declName.argumentNames == nil,
              member.declName.baseName.sourceIdentifierName == rawValue,
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == module else { return nil }
        return Reference(primitive: self, qualified: true)
    }

    struct Reference {
        let primitive: ModelPrimitive
        let qualified: Bool

        var lookupName: String { qualified ? primitive.module : primitive.rawValue }
    }
}

/// A detached model can rule out conflicting bindings it can see. All roles use the same check before assigning
/// primitive meaning to its written name, and a known alias is followed before interpreting a type.
struct ModelPrimitiveBindings {
    let model: StructDeclSyntax?

    func declares(_ name: String) -> Bool {
        guard let model else { return false }
        return model.name.sourceIdentifierName == name
            || model.genericParameterClause?.parameters.contains(where: { $0.name.sourceIdentifierName == name }) == true
            || SourceDeclarationTypes.declaresMember(named: name, in: model.memberBlock.members)
    }

    func validate(
        _ reference: ModelPrimitive.Reference, at syntax: some SyntaxProtocol, lexical: Bool = false
    ) throws(SourceParseDiagnostic) {
        guard !reference.primitive.isWord else { return }
        let name = reference.lookupName
        guard lexical || declares(name) else { return }
        let primitive = reference.primitive
        let isCall = primitive == .assert
        let spelling = primitive.qualifiedName + (isCall ? "(...)" : "")
        let remedy = reference.qualified
            ? "Rename that declaration to use the `\(primitive.module)` module qualifier."
            : "Write `\(spelling)` to name the model primitive."
        throw SourceParseDiagnostic(message: "'\(name)' is declared in this scope.", source: syntax,
            expected: "the model primitive `\(primitive.qualifiedName)`", nextSafeAction: remedy)
    }

    func oneOfArgument(in expression: ExprSyntax, lexical: (String) -> Bool = { _ in false }) throws(SourceParseDiagnostic) -> ExprSyntax? {
        try argument(of: .oneOf, in: expression, lexical: lexical)
    }

    /// The values a state property starts from, written `#anyOf(values)`. A check starts from each of them.
    func anyOfArgument(in expression: ExprSyntax) throws(SourceParseDiagnostic) -> ExprSyntax? {
        if let call = expression.as(FunctionCallExprSyntax.self), ModelPrimitive.oneOf.call(in: call.calledExpression) != nil {
            throw SourceParseDiagnostic(message: "Write `#anyOf(values)` for the values a state property starts from.",
                source: call.calledExpression, expected: "`#oneOf` only inside a step, where it chooses a value for one step",
                nextSafeAction: "Replace `#oneOf` with `#anyOf` here.")
        }
        return try argument(of: .anyOf, in: expression, lexical: { _ in false })
    }

    private func argument(
        of primitive: ModelPrimitive, in expression: ExprSyntax, lexical: (String) -> Bool
    ) throws(SourceParseDiagnostic) -> ExprSyntax? {
        guard let call = expression.as(FunctionCallExprSyntax.self), call.arguments.count == 1,
              let argument = call.arguments.first, argument.label == nil,
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              let reference = primitive.call(in: call.calledExpression) else { return nil }
        try validate(reference, at: call.calledExpression, lexical: lexical(reference.lookupName))
        return argument.expression
    }

    func underlyingType(of written: TypeSyntax) throws(SourceParseDiagnostic) -> TypeSyntax {
        do { return try Gate.underlyingType(of: written, in: model) } catch {
            throw SourceParseDiagnostic(message: error.message, source: error.source)
        }
    }
}
