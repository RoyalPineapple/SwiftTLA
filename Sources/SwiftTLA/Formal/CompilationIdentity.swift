/// Identifies one canonical compiled specification.
public struct CompilationIdentity: Sendable, Hashable, CustomStringConvertible {
    public let value: String

    package init(value: String) {
        self.value = value
    }

    public var description: String { value }
}
