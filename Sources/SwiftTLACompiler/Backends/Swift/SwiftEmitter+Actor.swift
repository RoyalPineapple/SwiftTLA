import SwiftSyntax
import SwiftTLA

extension SwiftEmitter {
    func actorMembers() -> [DeclSyntax] {
        let typeName = model.machineTypeName
        let configurationParameters = machineParameters
        let appendedConfigurationParameters = configurationParameters.isEmpty
            ? ""
            : ", \(configurationParameters)"
        let configurationArguments = machineArguments
        let actionMembers = model.api.actions.isEmpty ? "" : """

                public func isEnabled(_ action: Action) throws -> \(nativeBoolType) {
                    try machine.isEnabled(action)
                }

                public func enabledActions() throws -> [Action] {
                    try machine.enabledActions()
                }

                public func send(_ action: Action) throws {
                    try machine.send(action)
                }

                /// Takes `action` as one step and nothing more, as the machine's `step(_:)` does.
                public func step(_ action: Action) throws {
                    try machine.step(action)
                }
                """
        return [
            DeclSyntax(stringLiteral: """
            public actor Actor {
                private var machine: \(typeName)

                public init(\(configurationParameters)) throws {
                    machine = try \(typeName).makeMachine(\(configurationArguments))
                }

                public init(_ initial: State\(appendedConfigurationParameters)) throws {
                    machine = try \(typeName).makeMachine(initial\(configurationArguments.isEmpty ? "" : ", \(configurationArguments)"))
                }

                public var state: State {
                    machine.state
                }

                \(actionMembers)
            }
            """)
        ]
    }
}
