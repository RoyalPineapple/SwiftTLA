import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

/// Writes each model word, `#when(c)`, `#oneOf(s)`, `#anyOf(s)` or `#choose(from: s) { test }`, as a call whose callee
/// is named `#when`, `#oneOf`, `#anyOf` or `#choose`. The callee token holds the `#` and the name, so every offset
/// stays where it was.
final class ModelWordCalls: SyntaxRewriter {
    static let words: Set<String> = ["when", "oneOf", "anyOf", "choose"]
    private(set) var changed = false

    override func visit(_ node: MacroExpansionExprSyntax) -> ExprSyntax {
        let name = node.macroName.text
        guard Self.words.contains(name), node.genericArgumentClause == nil,
              let visited = super.visit(node).as(MacroExpansionExprSyntax.self) else { return super.visit(node) }
        changed = true
        let callee = DeclReferenceExprSyntax(baseName: .identifier("#" + name,
            leadingTrivia: visited.pound.leadingTrivia + visited.pound.trailingTrivia + visited.macroName.leadingTrivia,
            trailingTrivia: visited.macroName.trailingTrivia))
        return ExprSyntax(FunctionCallExprSyntax(
            calledExpression: ExprSyntax(callee), leftParen: visited.leftParen, arguments: visited.arguments,
            rightParen: visited.rightParen, trailingClosure: visited.trailingClosure,
            additionalTrailingClosures: visited.additionalTrailingClosures))
    }
}

/// The function spellings the model words had before they became macros. A leftover one gets one clear error.
enum ModelWordSyntax {
    private static let renamed: [String: (word: String, example: String)] = [
        "require": ("#when", "try #when(condition)"),
        "oneOf": ("#oneOf", "try #oneOf(values)"),
        "anyOf": ("#anyOf", "#anyOf(values)"),
        "choose": ("#choose", "#choose(from: members) { test }")
    ]

    /// Throws for the first call written `require(c)`, `oneOf(s)`, `anyOf(s)` or `choose(from: s, ...)`, bare or
    /// qualified with `SwiftTLA.`, unless the model declares a name of its own spelled the same.
    static func rejectOldSpellings(in declaration: some DeclGroupSyntax) throws(SourceParseDiagnostic) {
        let finder = OldSpellings(viewMode: .sourceAccurate)
        finder.walk(declaration)
        guard let (call, name) = finder.found.first(where: { !finder.declared.contains($0.name) }),
              let renamed = renamed[name] else { return }
        throw SourceParseDiagnostic(message: "`\(name)` is now `\(renamed.word)`: write `\(renamed.example)`.",
            source: call.calledExpression, expected: "the model word `\(renamed.word)`",
            nextSafeAction: "Replace `\(name)(` with `\(renamed.word)(`.")
    }

    private final class OldSpellings: SyntaxVisitor {
        var found: [(call: FunctionCallExprSyntax, name: String)] = []
        var declared: Set<String> = []

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            if let name = Self.oldName(node.calledExpression), renamed[name] != nil {
                let first = node.arguments.first
                let matches = name == "choose"
                    ? first?.label?.text == "from"
                    : node.arguments.count == 1 && first?.label == nil && node.trailingClosure == nil
                if matches { found.append((node, name)) }
            }
            return .visitChildren
        }

        override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind { declare(node.name) }
        override func visit(_ node: IdentifierPatternSyntax) -> SyntaxVisitorContinueKind { declare(node.identifier) }
        override func visit(_ node: FunctionParameterSyntax) -> SyntaxVisitorContinueKind { declare(node.secondName ?? node.firstName) }
        override func visit(_ node: ClosureShorthandParameterSyntax) -> SyntaxVisitorContinueKind { declare(node.name) }
        override func visit(_ node: EnumCaseElementSyntax) -> SyntaxVisitorContinueKind { declare(node.name) }

        private func declare(_ name: TokenSyntax) -> SyntaxVisitorContinueKind {
            declared.insert(name.sourceIdentifierName)
            return .visitChildren
        }

        /// `name` or `SwiftTLA.name`.
        private static func oldName(_ callee: ExprSyntax) -> String? {
            if let reference = callee.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil {
                return reference.baseName.sourceIdentifierName
            }
            guard let member = callee.as(MemberAccessExprSyntax.self), member.declName.argumentNames == nil,
                  member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "SwiftTLA" else { return nil }
            return member.declName.baseName.sourceIdentifierName
        }
    }
}
