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
        let owner = system.own?.hasProcess == true ? ["_SwiftTLASystem._ownerFinished(self)"] : []
        let finished = owner + system.members.filter { !$0.isLinked }.map { member in
            let role = "self.`\(member.handle)`"
            return member.isCopies ? "\(role).values.allSatisfy { $0._finished }" : "\(role)._finished"
        }
        return """
            @_documentation(visibility: internal)
            public var _finished: SwiftTLA.TLAValue.BooleanLiteralType { \(finished.isEmpty ? "true" : finished.joined(separator: " && ")) }
            """
    }
}
