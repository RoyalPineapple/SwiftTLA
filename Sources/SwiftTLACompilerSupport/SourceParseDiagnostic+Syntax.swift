import Foundation
import SwiftSyntax
import SwiftTLA

extension SourceParseDiagnostic {
    package init<Node: SyntaxProtocol>(
        message: String,
        source: Node,
        expected: String = "a supported SwiftTLA declaration or expression",
        actual: String = "",
        nextSafeAction: String = "Rewrite this source fragment using the supported SwiftTLA builder form, then compile again.",
        replacementExpression: String? = nil
    ) {
        let fragment = replacementExpression == nil
            ? source.description.trimmingCharacters(in: .whitespacesAndNewlines) : source.trimmedDescription
        self.init(
            code: nil,
            message: message,
            source: fragment,
            sourcePath: [],
            sourceSpan: CompilerSourceSpan(
                location: .utf8Offset(source.positionAfterSkippingLeadingTrivia.utf8Offset),
                utf8Length: fragment.utf8.count
            ),
            expected: expected,
            actual: actual,
            nextSafeAction: nextSafeAction,
            replacementExpression: replacementExpression
        )
    }
}
