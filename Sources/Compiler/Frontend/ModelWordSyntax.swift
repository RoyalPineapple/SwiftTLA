import SwiftSyntax
import SwiftTLA
import enum SwiftTLAGateCore.Gate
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

enum ModelWordSyntax {
    static func rejectOldSpellings(in declaration: some DeclGroupSyntax) throws(SourceParseDiagnostic) {
        guard let old = Gate.oldWord(in: declaration) else { return }
        throw SourceParseDiagnostic(message: old.message, source: old.call.calledExpression, expected: "the model word `\(old.word)`",
            nextSafeAction: "Replace `\(old.name)(` with `\(old.word)(`.")
    }
}
