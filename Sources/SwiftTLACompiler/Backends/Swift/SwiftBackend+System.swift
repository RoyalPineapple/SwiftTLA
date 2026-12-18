import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

/// The members `@TLAModel` writes in a system: the specification that `SystemMachine` runs.
///
/// The system's own syntax gives the roles, the wires and the claims. Everything a member declares is named through
/// the member's type (`Phone.Action`, `Phone.Machine.SystemEffects`, `Phone.Machine.Property`), so Swift resolves it wherever
/// the member is declared and checks each wire against it. Nothing here reads a member's declaration.
extension SwiftBackend {
    /// The name of the system's checked machine.
    static let systemMachineName = "Interleaving"
    /// The name of the generated specification type.
    static let systemSpecificationName = "_SwiftTLASystem"

    /// The generated members of `declaration`, a system.
    package static func systemMembers(of declaration: some DeclGroupSyntax) throws -> [DeclSyntax] {
        guard let system = try WiredSystemSyntax.read(declaration), let host = declaration.as(StructDeclSyntax.self) else {
            return []
        }
        return try nativeDeclarations(systemSource(system, typeName: host.name.text))
    }

    static func systemSource(_ system: WiredSystemSyntax.System, typeName: String) -> String {
        let specification = systemSpecificationName, checked = systemMachineName
        func name(_ identifier: String) -> String { "`" + identifier + "`" }
        let index = Dictionary(uniqueKeysWithValues: system.members.enumerated().map { ($0.element.handle, $0.offset) })
        let typeOf = Dictionary(uniqueKeysWithValues: system.members.map { ($0.handle, $0.typeName) })

        var actionCases = system.members.map { "case \(name($0.handle))(\($0.typeName).Action)" }
        var wires: [String] = []
        for wire in system.wires {
            let delivery = PairedMachines.deliveryStepName(from: wire.senderHandle, effect: wire.effect)
            actionCases.append("case \(name(delivery))")
            var discard = "nil"
            if wire.unaccepted == .discard {
                let step = PairedMachines.discardStepName(from: wire.senderHandle, effect: wire.effect)
                actionCases.append("case \(name(step))")
                discard = "." + name(step)
            }
            let policy = switch wire.unaccepted {
            case .wait: ".wait"
            case .discard: ".discard"
            case .fail: ".fail"
            }
            let sender = typeOf[wire.senderHandle] ?? wire.senderHandle
            let receiver = typeOf[wire.receiverHandle] ?? wire.receiverHandle
            wires.append("""
            SwiftTLA.SystemWire(from: \(index[wire.senderHandle] ?? 0), \(sender).self, effect: \(String(reflecting: wire.effect)),
                payload: \(sender).Machine.SystemEffects._Payload.\(name(wire.effect)),
                to: \(index[wire.receiverHandle] ?? 0), \(receiver).self, action: \(wire.actionExpression.trimmedDescription),
                unaccepted: \(policy), delivery: .\(name(delivery)), discard: \(discard))
            """)
        }

        var ownProperties = system.claims.map(\.name)
        let overfill = !system.wires.isEmpty
        let unaccepted = system.wires.contains { $0.unaccepted == .fail }
        if overfill { ownProperties.append(PairedMachines.overfillCheckName) }
        if unaccepted { ownProperties.append(PairedMachines.unacceptedCheckName) }
        let propertyCases = ownProperties.map { "case \(name($0))" }
            + system.members.map { "case \(name($0.handle))(\($0.typeName).Machine.Property)" }

        let members = system.members.map { member in
            let role = name(member.handle)
            return """
            SwiftTLA.SystemMember(\(member.typeName).self, role: \(String(reflecting: member.handle)),
                action: { .\(role)($0) },
                memberAction: { action in
                    guard case .\(role)(let value) = action else { return nil }
                    return value
                },
                property: Property.\(role))
            """
        }
        let claims = system.claims.map { claim in
            let kind = switch claim.kind {
            case .invariant: "invariant"
            case .reachable: "reachable"
            case .temporal: "temporal"
            }
            return ".\(kind)(.\(name(claim.name)), name: \(String(reflecting: claim.name))) { $0.\(name(claim.name)) }"
        }
        func list(_ entries: [String]) -> String { entries.isEmpty ? "" : "\n" + entries.joined(separator: ",\n") + "\n" }
        let loads = system.members.enumerated().map { position, member in
            "_system.\(name(member.handle)) = try _models.model(\(position), as: \(member.typeName).self)"
        }

        return """
        /// The machine of the system: checked, every order of its members' own steps and of the deliveries on its wires;
        /// run, the order the engine model `SystemScheduling` picks.
        public typealias \(checked) = SwiftTLA.SystemMachine<\(specification)>

        /// How the system is checked. The checked machine is `\(checked)`.
        public enum Machine {
            public typealias Action = \(checked).Action
            public typealias Property = \(checked).Property
            public typealias ValidationScenario = \(checked).ValidationScenario
        }

        /// The system as `SystemMachine` runs it: its members, its wires and its claims, in the order written.
        public enum \(specification): SwiftTLA.SystemSpecification {
            public typealias Model = \(typeName)

            public enum Action: Hashable, Sendable {
                \(actionCases.joined(separator: "\n"))
            }

            public enum Property: Hashable, CaseIterable, Sendable {
                \(propertyCases.joined(separator: "\n"))

                public static var allCases: [Property] {
                    [\(ownProperties.map { "." + name($0) }.joined(separator: ", "))] + \(specification).memberProperties
                }
            }

            public static let name = \(String(reflecting: typeName))

            public static let members: [SwiftTLA.SystemMember<\(specification)>] = [
                \(members.joined(separator: ",\n"))
            ]

            public static let wires: [SwiftTLA.SystemWire<\(specification)>] = [\(list(wires))]

            public static let claims: [SwiftTLA.SystemClaim<\(specification)>] = [\(list(claims))]

            public static var queueOverfill: Property? { \(overfill ? "." + name(PairedMachines.overfillCheckName) : "nil") }

            public static var unacceptedMessage: Property? { \(unaccepted ? "." + name(PairedMachines.unacceptedCheckName) : "nil") }

            public static func load(_ _models: SwiftTLA.SystemModels) throws -> \(typeName) {
                try SwiftTLA._buildAuthoredModel { () throws -> \(typeName) in
                    var _system = \(typeName)()
                    \(loads.joined(separator: "\n"))
                    return _system
                }
            }
        }
        """
    }
}
