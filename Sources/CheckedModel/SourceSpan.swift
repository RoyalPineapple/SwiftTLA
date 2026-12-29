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
}
