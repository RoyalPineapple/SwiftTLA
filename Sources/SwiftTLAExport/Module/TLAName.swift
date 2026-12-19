import TLAPlusParser

/// An identifier that is valid in a TLA+ module.
///
/// The only way to make one is to pass the check, so the writer cannot put an invalid or
/// reserved word where a name goes.
public struct TLAName: Hashable, Sendable {
    public let text: String

    /// `nil` when `text` is not an identifier a TLA+ module may define.
    public init?(_ text: String) {
        guard text.isValidTLAPlusIdentifier(for: .variableName) else { return nil }
        self.text = text
    }
}
