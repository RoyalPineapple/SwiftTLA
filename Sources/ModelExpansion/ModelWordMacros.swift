import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SwiftTLACompilerSupport

// The model words `#when`, `#oneOf`, `#anyOf` and `#choose(from:)`. Each expands to one call of a SwiftTLA function,
// which a check or a machine runs inside the author's compiled method. The compiler reads the word itself from the
// model's source, so the expansion only has to run.
//
// Each word also checks the place it is written, from the declarations that enclose it (the macro's lexical context):
// the enclosing type, function, `init` or property, with their attributes and modifiers but not their bodies. The
// `@TLAModel` macro sees the whole model and checks the places this cannot tell apart: `#anyOf` in a computed
// property or a static one, which the lexical context of swift-syntax's hosts shows like a stored one.

public protocol WhenExpansion: ExpressionMacro {}
extension WhenExpansion {
    public static func expansion(
        of node: some FreestandingMacroExpansionSyntax, in context: some MacroExpansionContext
    ) throws -> ExprSyntax {
        ModelWord.when.expansion(of: node, in: context)
    }
}

public protocol OneOfExpansion: ExpressionMacro {}
extension OneOfExpansion {
    public static func expansion(
        of node: some FreestandingMacroExpansionSyntax, in context: some MacroExpansionContext
    ) throws -> ExprSyntax {
        ModelWord.oneOf.expansion(of: node, in: context)
    }
}

public protocol AnyOfExpansion: ExpressionMacro {}
extension AnyOfExpansion {
    public static func expansion(
        of node: some FreestandingMacroExpansionSyntax, in context: some MacroExpansionContext
    ) throws -> ExprSyntax {
        ModelWord.anyOf.expansion(of: node, in: context)
    }
}

public protocol ChooseExpansion: ExpressionMacro {}
extension ChooseExpansion {
    public static func expansion(
        of node: some FreestandingMacroExpansionSyntax, in context: some MacroExpansionContext
    ) throws -> ExprSyntax {
        ModelWord.choose.expansion(of: node, in: context)
    }
}

package enum ModelWord: String, CaseIterable, Sendable {
    case when, oneOf, anyOf, choose

    /// The claim marks. A claim is read, never run as a step.
    static let claimMarks: Set<String> = [
        "Invariant", "Reachable", "Eventually", "AlwaysEventually", "EventuallyAlways", "LeadsTo", "Temporal", "Constraint",
        "ActionConstraint", "Assumption", "StateView", "Symmetry",
        "Refinement"
    ]

    func expansion(of node: some FreestandingMacroExpansionSyntax, in context: some MacroExpansionContext) -> ExprSyntax {
        diagnose(node, in: context.lexicalContext, context: context)
        return expression(of: node, choices: "nil")
    }

    /// Reports a word written where it has no meaning, and a `#choose` without its trailing test.
    fileprivate func diagnose(_ node: some FreestandingMacroExpansionSyntax, in contexts: [Syntax],
                              context: some MacroExpansionContext) {
        if let problem = placementProblem(in: contexts) {
            context.diagnose(Diagnostic(node: Syntax(node), message: ModelWordMessage(message: problem)))
        }
        if self == .choose, !Self.hasChoiceArguments(node) {
            context.diagnose(Diagnostic(node: Syntax(node), message: ModelWordMessage(
                message: "Write the test as a trailing closure: `#choose(from: members) { $0 > 1 }`.")))
        }
    }

    static func hasChoiceArguments(_ node: some FreestandingMacroExpansionSyntax) -> Bool {
        node.arguments.count == 1 && node.arguments.first?.label?.text == "from"
            && node.trailingClosure != nil && node.additionalTrailingClosures.isEmpty
    }

    /// Freestanding words and the process type-checking witness have no active
    /// script. The operation rewriter binds its own script after expanding words.
    func expression(of node: some FreestandingMacroExpansionSyntax, choices: ExprSyntax? = nil) -> ExprSyntax {
        if self == .when { return "SwiftTLA._when(\(raw: WhenReason.arguments(node.arguments)))" }
        if self == .oneOf {
            let argument = choices.map { ", choices: \($0.trimmedDescription)" } ?? ""
            return "SwiftTLA._oneOf(\(raw: WhenReason.oneOfArguments(node.arguments))\(raw: argument))"
        }
        if self == .anyOf { return "SwiftTLA._anyOf(\(node.arguments.trimmed))" }
        let members = node.arguments.first
        let test = node.trailingClosure.map { ExprSyntax($0) } ?? node.arguments.dropFirst().first?.expression
        return "SwiftTLA._choose(from: \(members?.expression.trimmed ?? "[]"), where: \(test?.trimmed ?? "{ _ in false }"))"
    }

    /// Why the word cannot stand where it is written, or `nil` when it can. `contexts` runs from the innermost
    /// enclosing declaration outwards.
    package func placementProblem(in contexts: [Syntax]) -> String? {
        // A word written inside another word's arguments (`#when(#choose(from: xs) { … } == x)`) expands with no context:
        // the outer word has already been checked where it stands.
        if contexts.isEmpty { return nil }
        let declarations = contexts.filter { context in
            !context.is(TryExprSyntax.self) && !context.is(AwaitExprSyntax.self) && !context.is(UnsafeExprSyntax.self)
                && !context.is(ClosureExprSyntax.self) && !context.isProtocol(FreestandingMacroExpansionSyntax.self)
        }
        let typeIndex = declarations.firstIndex { $0.asProtocol(DeclGroupSyntax.self) != nil }
        // A model is a struct; an extension may be one of a model.
        let inModel = typeIndex.map { declarations[$0].is(StructDeclSyntax.self) || declarations[$0].is(ExtensionDeclSyntax.self) }
            ?? false
        // The member of the type that holds the word, and the declarations inside that member (locals, accessors).
        let inner = declarations.prefix(upTo: typeIndex ?? declarations.endIndex)
        let member = inner.last
        let word = "`#\(rawValue)`"
        switch self {
        case .anyOf:
            let placement = "Write it as the value of a stored state property, `private(set) var ready = #anyOf(0...1)`, "
                + "or in the model's `init`."
            guard inModel, let member else { return "\(word) gives the values a model's state starts from. " + placement }
            if member.is(InitializerDeclSyntax.self) { return nil }
            // The compiler shows a stored property as its declaration; swift-syntax's own hosts show its binding.
            if member.is(VariableDeclSyntax.self) || member.is(PatternBindingSyntax.self) {
                if !inner.dropLast().contains(where: { $0.is(AccessorDeclSyntax.self) || $0.is(FunctionDeclSyntax.self) }) {
                    return nil
                }
            }
            return "\(word) gives the values a state property starts from, and a step chooses with `try #oneOf(values)`. "
                + placement
        case .when, .oneOf, .choose:
            let place = "Write it in an @Action, a @Step, an instance @Process, or a helper func they call."
            guard inModel, let member else { return "\(word) is a model word. " + place }
            guard self != .choose else { return nil }
            if member.is(InitializerDeclSyntax.self) {
                return self == .when
                    ? "An `init` sets where the model starts, and \(word) refuses a step. " + place
                    : "An `init` sets where the model starts. Write `#anyOf(values)` for the values a state property starts from."
            }
            if member.is(VariableDeclSyntax.self) || member.is(PatternBindingSyntax.self) || member.is(SubscriptDeclSyntax.self) {
                let start = self == .oneOf ? " For the values a state property starts from, write `#anyOf(values)`." : ""
                return "\(word) is part of a step, and a property is a claim or a value, which takes no step. " + place + start
            }
            guard let function = member.as(FunctionDeclSyntax.self) else { return nil }
            let marks = function.attributes.compactMap { $0.as(AttributeSyntax.self).flatMap(SourceDeclarationTypes.attributeName) }
            let instanceProcess = marks.contains("Process") && !function.modifiers.contains { $0.name.text == "static" }
            if !instanceProcess, function.signature.effectSpecifiers?.asyncSpecifier != nil {
                return "A static process or an async procedure orders its steps. Write \(word) in an instance @Process or a step it awaits."
            }
            if let claim = marks.first(where: { Self.claimMarks.contains($0) }) {
                return "\(word) is part of a step, and `\(function.name.text)` is a claim (@\(claim)), which takes no step. "
                    + place
            }
            return nil
        }
    }
}

/// A checked implicit region was already authored inside its model. Expand
/// its words here because the compiler does not supply that lexical model to
/// an expression macro nested in a declaration generated by another macro.
final class GeneratedProcessWords: SyntaxRewriter {
    override func visit(_ node: MacroExpansionExprSyntax) -> ExprSyntax {
        let visited = super.visit(node)
        guard let word = ModelWord(rawValue: node.macroName.text), word != .anyOf,
              let expansion = visited.as(MacroExpansionExprSyntax.self) else { return visited }
        return word.expression(of: expansion, choices: "nil")
            .with(\.leadingTrivia, node.leadingTrivia).with(\.trailingTrivia, node.trailingTrivia)
    }

    /// The words this rewriter expands never run their own macro, so check each one where the author wrote it.
    /// `lexicalContext` holds the declarations around the body's function. A word inside another word's arguments
    /// is checked as the compiler checks it: with no context.
    static func diagnose(_ body: some SyntaxProtocol, outside lexicalContext: [Syntax], in context: some MacroExpansionContext) {
        let words = ExpandedWords(viewMode: .sourceAccurate)
        words.walk(body)
        for (word, node) in words.found {
            let nested = sequence(first: Syntax(node), next: \.parent).dropFirst().contains { ancestor in
                ancestor.as(MacroExpansionExprSyntax.self).flatMap { ModelWord(rawValue: $0.macroName.text) } != nil
            }
            word.diagnose(node, in: nested ? [] : node.allMacroLexicalContexts() + lexicalContext, context: context)
        }
    }
}

/// The words `GeneratedProcessWords` expands, in source order.
private final class ExpandedWords: SyntaxVisitor {
    var found: [(ModelWord, MacroExpansionExprSyntax)] = []

    override func visit(_ node: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind {
        if let word = ModelWord(rawValue: node.macroName.text), word != .anyOf { found.append((word, node)) }
        return .visitChildren
    }
}

package struct ModelWordMessage: DiagnosticMessage {
    package let message: String
    package var diagnosticID: MessageID { MessageID(domain: "SwiftTLA", id: "model-word-placement") }
    package var severity: DiagnosticSeverity { .error }
}
