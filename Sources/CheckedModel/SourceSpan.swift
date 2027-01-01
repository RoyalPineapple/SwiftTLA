/// Where a node was written in the author's Swift: a file and a UTF-8 byte range in it.
///
/// Every node of a checked model carries one, so anything reported later, by the gate or by a
/// checker reading the exported TLA+, can point at the authored line.
public struct SourceSpan: Hashable, Sendable, Codable {
    public let file: String
    public let utf8: Range<Int>

    public init(file: String, utf8: Range<Int>) {
        self.file = file
        self.utf8 = utf8
    }

    private enum CodingKeys: String, CodingKey { case file, utf8 }

    /// Writes nothing when the encoder's `omitsSourceSpans` is `true`, so a digest of a model
    /// depends on what the model says and not on where in its file it was written.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        guard encoder.userInfo[.omitsSourceSpans] as? Bool != true else { return }
        try container.encode(file, forKey: .file)
        try container.encode(utf8, forKey: .utf8)
    }
}

extension CodingUserInfoKey {
    /// `true` leaves every ``SourceSpan`` out of the encoding.
    public static let omitsSourceSpans = CodingUserInfoKey(rawValue: "SwiftTLA.omitsSourceSpans")!
}
