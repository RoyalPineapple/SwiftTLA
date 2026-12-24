import SwiftTLAGateCore

extension SwiftBackend {
    /// The composer's key for a state of the author's struct `type` (`_linkedKey`): the struct itself, told apart by
    /// every field it stores, whatever the author's own `==` says. Its state fields and settings, where each process
    /// stands, and what its last step said when it says anything (`says`). The witness holds the struct and copies none
    /// of its fields.
    package static func stateKeyMembers(of type: String, storage: Gate.NativeStorage, says: Bool) -> [String] {
        let stored = (storage.state + storage.settings).map { "`\($0)`" } + storage.positions.map(\.storage)
        func read(_ model: String) -> [String] {
            stored.map { "\(model).\($0)" }
                + (says ? ["\(model)._swiftTLAOutputs._said.map(type(of: \(model)._swiftTLAOutputs)._observation)"] : [])
        }
        let equal = zip(read("_lhs._model"), read("_rhs._model")).map { "\($0) == \($1)" }
        return [
            """
            @_documentation(visibility: internal)
            public struct _SwiftTLAStateKey: Swift.Hashable {
                let _model: \(type)
                public static func == (_lhs: Self, _rhs: Self) -> SwiftTLA.TLAValue.BooleanLiteralType {
                    \(equal.isEmpty ? "true" : equal.joined(separator: "\n&& "))
                }
                public func hash(into _hasher: inout Swift.Hasher) {
                    \(read("_model").map { "_hasher.combine(\($0))" }.joined(separator: "\n"))
                }
            }
            """,
            """
            @_documentation(visibility: internal)
            public var _linkedKey: Swift.AnyHashable { Swift.AnyHashable(_SwiftTLAStateKey(_model: self)) }
            """
        ]
    }
}
