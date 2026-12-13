/// Build-time source range of an authored declaration or When guard. Columns count UTF-8 bytes.
public struct AuthoredBranchLocation: Hashable, Sendable, CustomStringConvertible {
    public let file: String
    public let line: Int
    public let column: Int
    public let endLine: Int
    public let endColumn: Int

    public init(file: String, line: Int, column: Int, endLine: Int, endColumn: Int) {
        self.file = file
        self.line = line
        self.column = column
        self.endLine = endLine
        self.endColumn = endColumn
    }

    public var description: String { "\(file):\(line):\(column)" }
}

/// One native yield before equal destinations are coalesced by the successor visitor.
public struct NativeBranchYield: Equatable, Sendable {
    public let arm: Int?
    public let retained: Bool

    @_documentation(visibility: internal)
    public init(arm: Int?, retained: Bool) {
        self.arm = arm
        self.retained = retained
    }
}
