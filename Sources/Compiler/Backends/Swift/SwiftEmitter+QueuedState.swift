import SwiftSyntax

extension SwiftEmitter {
    /// A machine without carried refinement storage writes its state compactly for the checker's queue: each field of
    /// `State`, then each compiler-owned field, in declaration order. The library writes each value; the configuration
    /// stays with the machine that decodes.
    var writesQueuedState: Bool { model.carriedFields.isEmpty }

    func queuedStateCodingDeclarations(hidden: [String], appendedArguments: String) throws -> [DeclSyntax] {
        let fields = model.api.variables.map(\.swiftIdentifier)
        let encode = (fields.map { "_execution.state.\($0)" } + hidden.map { "_execution.\($0)" })
            .map { "try SwiftTLA._queuedEncode(\($0), into: &writer)" }.joined(separator: "\n")
        let state = "State(" + fields.map { "\($0): try SwiftTLA._queuedDecode(from: &reader)" }
            .joined(separator: ", ") + ")"
        let snapshot = "Snapshot(state: _state" + hidden.map { ", \($0): try SwiftTLA._queuedDecode(from: &reader)" }.joined() + ")"
        return try nativeDeclarations("""
        @_documentation(visibility: internal)
        public func _encodeQueuedState(into writer: inout SwiftTLA._QueuedStateWriter) throws {
            \(encode)
        }
        @_documentation(visibility: internal)
        public func _decodingQueuedState(from reader: inout SwiftTLA._QueuedStateReader) throws -> Self {
            let _state = \(state)
            return Self(execution: \(snapshot)\(appendedArguments))
        }
        """)
    }
}
