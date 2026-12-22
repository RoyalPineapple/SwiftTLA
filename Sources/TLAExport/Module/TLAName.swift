import SwiftTLAFormalStrings
import TLAPlusParser

/// An identifier that is valid in a TLA+ module.
///
/// Public callers supply an ordinary declaration name. A module header or record field
/// can admit a contextual keyword that the variable grammar would reject.
public struct TLAName: Hashable, Sendable {
    public let text: String

    /// `nil` when `text` is not an identifier a TLA+ module may define.
    public init?(_ text: String) {
        guard text.isValidTLAPlusIdentifier(for: .variableName) else { return nil }
        self.text = text
    }

    /// A name the export writes itself: an operator, module or field it knows, or one it composes from
    /// such a name and its own suffixes. One that is not an identifier is a defect in the export.
    init(known text: String) {
        precondition(text.isValidTLAPlusIdentifier(for: .variableName), "The export wrote '\(text)' as a TLA+ name.")
        self.text = text
    }

    init?(field text: String) {
        guard DeclarationNames.isTLARecordFieldName(text) else { return nil }
        self.text = text
    }

    init?(module text: String) {
        if !text.isValidTLAPlusIdentifier(for: .variableName) {
            let header = TLAPlusParser.Parser.parse(source: "---- MODULE \(text) ----\n====\n")
            guard !header.hasError, header.module.header.name.text == text else { return nil }
        }
        self.text = text
    }
}
