import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

/// The members `@TLAModel` writes in a system: the specification that `SystemMachine` runs.
///
/// The system's own syntax gives the roles, the wiring and the claims. Everything a member declares is named through
/// the member's type (`Phone.Machine.Action`, `Phone.Machine.SystemEffects`, `Phone.Machine.Property`), so Swift resolves
/// it wherever the member is declared and checks each line against it. Nothing here reads a member's declaration: Swift
/// tells a passed-through action from a passed-through effect, and names an effect the wiring leaves out.
///
/// The system is a member of other systems: its `Machine` is its `Interleaving`, whose `SystemEffects` are the effects
/// its `Passthrough` lines pass out.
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

        var actionCases: [String] = [], descriptions: [String] = []
        var wires: [String] = []
        for wire in system.wires {
            let delivery = PairedMachines.deliveryStepName(from: wire.senderHandle, effect: wire.effect)
            actionCases.append("case \(name(delivery))")
            descriptions.append("case .\(name(delivery)): \(String(reflecting: delivery))")
            var discard = "nil"
            if wire.unaccepted == .discard {
                let step = PairedMachines.discardStepName(from: wire.senderHandle, effect: wire.effect)
                actionCases.append("case \(name(step))")
                descriptions.append("case .\(name(step)): \(String(reflecting: step))")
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
                payload: \(sender).Machine.SystemEffects._Payload().\(name(wire.effect)),
                to: \(index[wire.receiverHandle] ?? 0), \(receiver).self, action: \(wire.actionExpression.trimmedDescription),
                unaccepted: \(policy), delivery: .\(name(delivery)), discard: \(discard))
            """)
        }

        // A passthrough line is the system's action `_input_name(member's action)`. Swift tells what the line names
        // from the member's `SystemActions` entry: an action (a value), an action with arguments (a call that takes
        // them) or neither (an effect). The system's own `SystemActions` lift each entry into the system's `Action`, so
        // the name means the same to a model holding the system, and the system's `Action` declares the entry's value.
        // The inside steps of a member, under its role. A member of `@Action` steps has none.
        for member in system.members {
            let inside = WiredSystemSyntax.insideCaseName(member.handle)
            actionCases.append("case \(name(inside))(\(member.typeName).Machine.Action)")
            descriptions.append("case .\(name(inside))(let action): \"\(inside)(\\(action))\"")
        }
        var passthroughs: [String] = [], entries: [String] = []
        // The system's own effect family, from the same lines: `_systemOutput` gives an `Effect` only for a name that is
        // no action of the member, and `_Payload` gives its values only for an effect. A probe of each line tells the
        // family's `_EveryEffect` whether the name is an effect, which a model holding the system must name.
        var effects: [String] = [], payloads: [String] = [], probes: [String] = [], everyName: [String] = []
        for (line, passthrough) in system.passthroughs.enumerated() {
            let member = typeOf[passthrough.memberHandle] ?? passthrough.memberHandle
            let input = WiredSystemSyntax.inputCaseName(passthrough.publicName)
            let entry = "\(member).Machine.SystemActions().\(name(passthrough.name))"
            let unwrap = "{ if case .\(name(input))(let action) = $0 { action } else { nil } }"
            let publicName = name(passthrough.publicName), probe = "_Probe_\(line)_\(passthrough.publicName)"
            actionCases.append("case \(name(input))(\(member).Machine.Action)")
            actionCases.append("public static let \(publicName) = SystemActions().\(publicName)._value")
            descriptions.append("""
            case .\(name(input))(let action): SwiftTLA._systemPassthroughDescription(\(String(reflecting: passthrough.publicName)), action)
            """)
            entries.append("""
            public let \(publicName) = \(entry)._lifted(Action.\(name(input)), \(unwrap))
            public static let \(publicName) = SwiftTLA._systemActionName(Self(), \(entry))
            """)
            passthroughs.append("""
            SwiftTLA.SystemPassthrough(member: \(index[passthrough.memberHandle] ?? 0), \(member).self, \(entry),
                written: \(String(reflecting: passthrough.name)), name: \(String(reflecting: passthrough.publicName)),
                action: Action.\(name(input)), memberAction: \(unwrap))
            """)
            effects.append("public static let \(publicName) = SwiftTLA._systemOutput(Effect(), \(entry))")
            payloads.append("""
            public let \(publicName) = \(member).Machine.SystemEffects._Payload().\(name(passthrough.name))
            """)
            probes.append("public enum \(probe): SwiftTLA._SystemOutputProbe { public static let value = Effect.\(publicName) }")
            everyName.append("associatedtype \(publicName): SwiftTLA.SystemNameMark = \(probe).Kind._Unnamed")
        }
        // Every effect of every member is named once: a type of the member's `_EveryEffect` protocol with a type alias
        // for each name the wiring gives the member. Swift names an effect that it leaves out. A passed-through action
        // is one more alias, which the protocol does not ask for or has a default for.
        let everyEffect = system.members.map { member in
            let names = system.wires.filter { $0.senderHandle == member.handle }.map(\.effect)
                + system.passthroughs.filter { $0.memberHandle == member.handle }.map(\.name)
                + system.ignored.filter { $0.memberHandle == member.handle }.flatMap(\.effects)
            return """
            /// Every effect of `\(member.handle)` is wired, passed through or ignored.
            private enum \(name("_EveryEffectOf_" + member.handle)): \(member.typeName).Machine.SystemEffects._EveryEffect {
                \(names.map { "typealias \(name($0)) = SwiftTLA.SystemNamed" }.joined(separator: "\n"))
            }
            """
        }

        var ownProperties = system.claims.map(\.name)
        let overfill = !system.wires.isEmpty
        let unaccepted = system.wires.contains { $0.unaccepted == .fail }
        if overfill { ownProperties.append(PairedMachines.overfillCheckName) }
        if unaccepted { ownProperties.append(PairedMachines.unacceptedCheckName) }
        let propertyCases = ownProperties.map { "case \(name($0))" }
            + system.members.map { "case \(name($0.handle))(\($0.typeName).Machine.Property)" }

        let members = system.members.map { member in
            let role = name(member.handle), inside = name(WiredSystemSyntax.insideCaseName(member.handle))
            return """
            SwiftTLA.SystemMember(\(member.typeName).self, role: \(String(reflecting: member.handle)),
                action: Action.\(inside),
                memberAction: { action in
                    guard case .\(inside)(let memberAction) = action else { return nil }
                    return memberAction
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

        /// The machine of the system, as a model holding it names it.
        public typealias Machine = \(checked)

        /// The system as `SystemMachine` runs it: its members, its wiring and its claims, in the order written.
        public enum \(specification): SwiftTLA.SystemSpecification {
            public typealias Model = \(typeName)

            /// The system's effects, as a model holding it wires, passes through or ignores them: its passed-through
            /// effects, by their public names.
            public enum SystemEffects: SwiftTLA.WiredEffects {
                public struct Effect: Swift.Sendable, SwiftTLA.SystemOutputKind {
                    public typealias _Unnamed = SwiftTLA.SystemUnnamedEffect
                    private init() {}
                    \(effects.joined(separator: "\n"))
                }

                \(probes.joined(separator: "\n"))

                /// Every passthrough of the system, for the check that a model holding it names each effect: a
                /// passed-through action has a default, a passed-through effect none that a model holding it can use.
                public protocol _EveryEffect {
                    \(everyName.joined(separator: "\n"))
                }

                /// The values each passed-through effect carries, as the member's own family gives them.
                @dynamicMemberLookup
                public struct _Payload {
                    public init() {}
                    \(payloads.joined(separator: "\n"))
                    public subscript(dynamicMember _: Swift.String) -> SwiftTLA.SystemNoPayload { SwiftTLA.SystemNoPayload() }
                }
            }

            /// One action for each passed-through action, by its public name, the deliveries and discards of the wires,
            /// and the inside steps of each member. A member's other actions are not the system's.
            public enum Action: Hashable, Sendable, CustomStringConvertible {
                \(actionCases.joined(separator: "\n"))

                /// A passed-through action is shown by its public name and the member's arguments: `record(value: 2)`.
                public var description: Swift.String {
                    switch self {
                    \(descriptions.joined(separator: "\n"))
                    }
                }
            }

            /// The system's passed-through actions, as a model holding the system names them.
            @dynamicMemberLookup
            public struct SystemActions: Swift.Sendable {
                public init() {}
                \(entries.joined(separator: "\n"))
                public subscript(dynamicMember _: Swift.String) -> SwiftTLA.SystemNoAction { SwiftTLA.SystemNoAction() }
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

            public static let passthroughs: [SwiftTLA.SystemPassthrough<\(specification)>] = [\(list(passthroughs))]

            \(everyEffect.joined(separator: "\n\n"))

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
