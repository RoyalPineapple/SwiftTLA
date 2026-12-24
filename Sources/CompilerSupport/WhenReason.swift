import SwiftSyntax
import SwiftSyntaxBuilder

/// The reason `#when` gives when it says no. The author may write one, `#when(ready, "Sandwich isn’t ready")`;
/// without one, the reason is the condition as written: `count < 2 does not hold`. The macro and the copy of an
/// action's leading checks both call `SwiftTLA._when` with the arguments this gives.
package enum WhenReason {
    /// The arguments of `#when` with the reason always present.
    package static func arguments(_ arguments: LabeledExprListSyntax) -> String {
        guard arguments.count == 1, let condition = arguments.first?.expression else { return arguments.trimmedDescription }
        // One line, however the condition was laid out.
        let text = condition.trimmed.description.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let reason = StringLiteralExprSyntax(content: "\(text) does not hold")
        return "\(condition.trimmedDescription), \(reason.description)"
    }

    /// The arguments of `#oneOf` with the reason it gives when there is no value: the collection as written.
    package static func oneOfArguments(_ arguments: LabeledExprListSyntax) -> String {
        guard arguments.count == 1, let elements = arguments.first?.expression else { return arguments.trimmedDescription }
        let text = elements.trimmed.description.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let reason = StringLiteralExprSyntax(content: "#oneOf(\(text)) has no value to choose")
        return "\(elements.trimmedDescription), \(reason.description)"
    }
}
