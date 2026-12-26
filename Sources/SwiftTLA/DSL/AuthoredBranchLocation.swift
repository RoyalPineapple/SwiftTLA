/// Build-time source range of an authored declaration or When guard. Columns count UTF-8 bytes.
public struct AuthoredBranchLocation: Codable, Hashable, Sendable, CustomStringConvertible {
    /// The path supplied by the compiler or tooling host for explicit local lookup.
    public let file: String
    /// The portable module and file name when known, or the file name alone.
    public let fileID: String
    public let line: Int
    public let column: Int
    public let endLine: Int
    public let endColumn: Int

    /// Whether this is where a call is that names `file` as its `#fileID`, at `line` and `column`.
    package func locates(file: String, line: UInt, column: UInt) -> Bool {
        UInt(self.line) == line && UInt(self.column) == column && (file == fileID || file.hasSuffix("/" + fileID))
    }

    public init(file: String, line: Int, column: Int, endLine: Int, endColumn: Int, fileID: String? = nil) {
        self.file = file
        let parts = fileID?.split(separator: "/", omittingEmptySubsequences: false)
        if let fileID, let parts, parts.count == 2,
           parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
           !fileID.contains(where: { $0 == "\\" || $0 == ":" || $0.isNewline }) {
            self.fileID = fileID
        } else {
            self.fileID = Self.baseName(of: file)
        }
        self.line = line
        self.column = column
        self.endLine = endLine
        self.endColumn = endColumn
    }

    public var description: String { "\(fileID):\(line):\(column)" }

    package static func baseName(of file: String) -> String {
        file.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? "<source>"
    }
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
