import enum SwiftTLAGateCore.Gate

extension SwiftBackend {
    /// Completion for the native checker's process stop test.
    package static func finishedProcesses(positions: [(storage: String, family: Bool)]) -> String {
        let finished = positions.isEmpty ? "true" : positions.map { position in
            position.family ? "\(position.storage).values.allSatisfy { $0 == .finished }" : "\(position.storage) == .finished"
        }.joined(separator: " && ")
        return """
            @_documentation(visibility: internal)
            public var _finished: SwiftTLA.TLAValue.BooleanLiteralType { \(finished) }
            """
    }

    /// Owned processes share their holder's completion condition.
    package static func finishedHolder(_ system: WiredSystemSyntax.System) -> String {
        let positions = system.own.map { Gate.NativeStorage($0.view, checked: $0.storage).positions } ?? []
        let ownFinished = positions.map { position in
            position.family != nil ? "\(position.storage).values.allSatisfy { $0 == .finished }"
                : "\(position.storage) == .finished"
        }
        let memberFinished = system.members.map { "SwiftTLA._ownedMemberFinished(self.`\($0.handle)`)" }
        let finished = ownFinished + memberFinished
        return """
            @_documentation(visibility: internal)
            public var _finished: SwiftTLA.TLAValue.BooleanLiteralType { \(finished.isEmpty ? "true" : finished.joined(separator: " && ")) }
            """
    }
}
