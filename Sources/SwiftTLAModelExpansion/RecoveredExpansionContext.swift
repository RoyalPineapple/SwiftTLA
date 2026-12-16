import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// The checked reparse preserves the plugin's source bytes. Locate its nodes relative to the
/// original syntax, whose file and position the plugin context still owns.
package final class RecoveredExpansionContext: MacroExpansionContext {
    let base: any MacroExpansionContext
    let original: Syntax
    let converter: SourceLocationConverter

    package init(base: any MacroExpansionContext, original: some SyntaxProtocol, reparsed: some SyntaxProtocol) {
        self.base = base
        self.original = Syntax(original)
        self.converter = SourceLocationConverter(fileName: "", tree: reparsed.root)
    }

    package var lexicalContext: [Syntax] { base.lexicalContext }

    package func makeUniqueName(_ name: String) -> TokenSyntax { base.makeUniqueName(name) }

    package func diagnose(_ diagnostic: Diagnostic) {
        base.diagnose(Diagnostic(node: original,
            position: original.position.advanced(by: diagnostic.position.utf8Offset),
            message: diagnostic.diagMessage, highlights: []))
    }

    package func location(
        of node: some SyntaxProtocol, at position: PositionInSyntaxNode, filePathMode: SourceLocationFilePathMode
    ) -> AbstractSourceLocation? {
        guard let origin = base.location(of: original, at: .beforeLeadingTrivia, filePathMode: filePathMode),
              let lineToken = origin.line.as(IntegerLiteralExprSyntax.self)?.literal.text, let line = Int(lineToken),
              let columnToken = origin.column.as(IntegerLiteralExprSyntax.self)?.literal.text, let column = Int(columnToken)
        else { return nil }

        let offset: AbsolutePosition
        switch position {
        case .beforeLeadingTrivia: offset = node.position
        case .afterLeadingTrivia: offset = node.positionAfterSkippingLeadingTrivia
        case .beforeTrailingTrivia: offset = node.endPositionBeforeTrailingTrivia
        case .afterTrailingTrivia: offset = node.endPosition
        @unknown default: return nil
        }
        let local = converter.location(for: offset)
        return AbstractSourceLocation(file: origin.file, line: "\(literal: line + local.line - 1)",
            column: "\(literal: local.line == 1 ? column + local.column - 1 : local.column)")
    }
}
