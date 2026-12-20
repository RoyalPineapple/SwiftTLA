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
/// its `Passthrough` lines pass out, and the outputs of its own part.
///
/// A model's own state and `@Action` methods are one more box, the first, with the role `self`: its machine is the
/// `OwnMachine` that the plain pipeline generates from the struct without its members (`ownPart`). Its actions and the
/// effects it requests that no wire carries are passthroughs of that box under their own names. A step of an own action
/// runs the author's method on the whole struct, which may read and call the members: the specification's `requesting`,
/// `perform` and `store` mark, run and store it back.
extension SwiftBackend {
    /// The name of the system's checked machine.
    static let systemMachineName = "Interleaving"
    /// The name of the generated specification type.
    static let systemSpecificationName = "_SwiftTLASystem"
    /// The name of the machine of a model's own part, its box `self`.
    static let ownMachineName = "OwnMachine"

    /// The generated members of `system`, the model `typeName`. `own` is the compiled own part, when it has one: its
    /// members are emitted next to the system's.
    package static func systemMembers(_ system: WiredSystemSyntax.System, typeName: String, own: MacroCompilation?) throws
        -> [DeclSyntax] {
        guard let own else { return try nativeDeclarations(systemSource(system, typeName: typeName)) }
        guard own.isSystemMember, own.surface.authoredStruct?.process == nil else {
            throw SourceParseDiagnostic(message: "The own part of a model with members takes independent @Action steps: "
                + "no Configuration and no @Process. A member may have a @Process.",
                source: system.source)
        }
        return try members(for: own.ownPart()) + nativeDeclarations(systemSource(system, typeName: typeName))
    }

    /// The `@Linked` members the model's own code can send to through their doors: all of them, when the model has
    /// code of its own.
    static func sendTargets(_ system: WiredSystemSyntax.System) -> [WiredSystemSyntax.System.Member] {
        system.own == nil ? [] : system.members.filter(\.isLinked)
    }

    /// The `@Outputs` methods of the `@Linked` members: each is a wire, since the member's outputs are in flight. An
    /// `@Owned` member's method takes its outputs inside the step that makes them (`SystemHandler`).
    static func inFlightHandlers(_ system: WiredSystemSyntax.System) -> [WiredSystemSyntax.Handler] {
        let linked = Set(system.members.filter(\.isLinked).map(\.handle))
        return system.handlers.filter { linked.contains($0.memberHandle) }
    }

    static func systemSource(_ system: WiredSystemSyntax.System, typeName: String) -> String {
        let specification = systemSpecificationName, checked = systemMachineName
        func name(_ identifier: String) -> String { "`" + identifier + "`" }
        // A `@Linked` member's property locks its getter: generated code reaches its storage, `_name`.
        let peers = Set(system.members.filter(\.isLinked).map(\.handle))
        func storage(_ handle: String) -> String { peers.contains(handle) ? "_" + handle : handle }
        // The boxes: the own part first, then the members, each with the machine that a step of the box runs.
        let ownRole = WiredSystemSyntax.ownRole
        let boxes = (system.own == nil ? [] : [(handle: ownRole, machine: typeName + "." + ownMachineName)])
            + system.members.map { (handle: $0.handle, machine: $0.typeName + ".Machine") }
        let index = Dictionary(uniqueKeysWithValues: boxes.enumerated().map { ($0.element.handle, $0.offset) })
        let machineOf = Dictionary(uniqueKeysWithValues: boxes.map { ($0.handle, $0.machine) })

        var actionCases: [String] = [], descriptions: [String] = []
        var wires: [String] = []
        for wire in system.wires {
            let delivery = SystemFormalNames.deliveryStepName(from: wire.senderHandle, effect: wire.effect)
            actionCases.append("case \(name(delivery))")
            descriptions.append("case .\(name(delivery)): \(String(reflecting: delivery))")
            let sender = machineOf[wire.senderHandle] ?? wire.senderHandle
            let receiver = machineOf[wire.receiverHandle] ?? wire.receiverHandle
            wires.append("""
            SwiftTLA.SystemWire(from: \(index[wire.senderHandle] ?? 0), \(sender).self, effect: \(String(reflecting: wire.effect)),
                payload: \(sender).SystemEffects._Payload().\(name(wire.effect)),
                to: \(index[wire.receiverHandle] ?? 0), \(receiver).self, action: \(wire.actionExpression.trimmedDescription),
                capacity: \(wire.capacity), delivery: .\(name(delivery)))
            """)
        }
        // An `@Outputs` method takes every output of its member through a wire of its own, after the written wires: its
        // step runs the method on the whole model with the member's typed `Output`.
        for handler in inFlightHandlers(system) {
            let delivery = SystemFormalNames.deliveryStepName(from: handler.memberHandle, effect: "outputs")
            actionCases.append("case \(name(delivery))")
            descriptions.append("case .\(name(delivery)): \(String(reflecting: delivery))")
            let sender = machineOf[handler.memberHandle] ?? handler.memberHandle
            wires.append("""
            SwiftTLA.SystemWire(from: \(index[handler.memberHandle] ?? 0), \(sender).self,
                handler: { _model, _output in try SwiftTLA._authoredStep(_model.\(name(handler.method))(_output)) },
                dropping: [\(handler.dropped.map { String(reflecting: $0) }.joined(separator: ", "))],
                capacity: \(handler.capacity), delivery: .\(name(delivery)))
            """)
        }
        // An `@Owned` member's `@Outputs` method runs inside the step that makes the output: no wire, no queue.
        let linkedHandles = Set(system.members.filter(\.isLinked).map(\.handle))
        let handlers = system.handlers.filter { !linkedHandles.contains($0.memberHandle) }.map { handler in
            let sender = machineOf[handler.memberHandle] ?? handler.memberHandle
            return """
            SwiftTLA.SystemHandler(from: \(index[handler.memberHandle] ?? 0), \(sender).self,
                handler: { _model, _output in try SwiftTLA._authoredStep(_model.\(name(handler.method))(_output)) },
                dropping: [\(handler.dropped.map { String(reflecting: $0) }.joined(separator: ", "))])
            """
        }
        // The model's own code sends to a `@Linked` member through its door, `$member.send(_:)`: a wire of its own from
        // the own part, after the `@Outputs` wires.
        for member in sendTargets(system) {
            let delivery = SystemFormalNames.deliveryStepName(from: ownRole, effect: "_send_" + member.handle)
            actionCases.append("case \(name(delivery))")
            descriptions.append("case .\(name(delivery)): \(String(reflecting: delivery))")
            wires.append("""
            SwiftTLA.SystemWire(sendingTo: \(index[member.handle] ?? 0), \(member.typeName).Machine.self,
                role: \(String(reflecting: member.handle)), capacity: 1, delivery: .\(name(delivery)))
            """)
        }
        let observed = observedMembers(system, typeName: typeName, machineOf: machineOf)

        // A passthrough line is the system's action `_input_name(member's action)`. Swift tells what the line names
        // from the member's `SystemActions` entry: an action (a value), an action with arguments (a call that takes
        // them) or neither (an effect). The system's own `SystemActions` lift each entry into the system's `Action`, so
        // the name means the same to a model holding the system, and the system's `Action` declares the entry's value.
        // The inside steps of a box, under its role. A box of `@Action` steps has none.
        for box in boxes {
            let inside = WiredSystemSyntax.insideCaseName(box.handle)
            actionCases.append("case \(name(inside))(\(box.machine).Action)")
            descriptions.append("case .\(name(inside))(let action): \"\(inside)(\\(action))\"")
        }
        var passthroughs: [String] = [], entries: [String] = []
        // The system's own effect family, from the same lines: `_systemOutput` gives an `Effect` only for a name that is
        // no action of the member, and `_Payload` gives its values only for an effect. A probe of each line tells the
        // family's `_EveryEffect` whether the name is an effect, which a model holding the system must name.
        var effects: [String] = [], payloads: [String] = [], probes: [String] = [], everyName: [String] = []
        var outputProbes: [String] = [], outputCases: [String] = [], outputReads: [String] = [], outputEquals: [String] = []
        for (line, passthrough) in system.passthroughs.enumerated() {
            let member = machineOf[passthrough.memberHandle] ?? passthrough.memberHandle
            let input = WiredSystemSyntax.inputCaseName(passthrough.publicName)
            let entry = "\(member).SystemActions().\(name(passthrough.name))"
            let unwrap = "{ if case .\(name(input))(let action) = $0 { action } else { nil } }"
            let publicName = name(passthrough.publicName), probe = "_Probe_\(line)_\(passthrough.publicName)"
            actionCases.append("case \(name(input))(\(member).Action)")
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
            public let \(publicName) = \(member).SystemEffects._Payload().\(name(passthrough.name))
            """)
            probes.append("public enum \(probe): SwiftTLA._SystemOutputProbe { public static let value = Effect.\(publicName) }")
            // The line's case of `Output`, whose value type Swift finds from the member: an effect's values, or `Never`
            // for an action, which no output carries.
            let payload = "_OutputPayload_\(line)"
            outputProbes.append("""
            public enum \(payload): SwiftTLA._SystemOutputPayloadProbe {
                public static let payload = SwiftTLA._systemOutputPayload(SystemEffects._Payload().\(publicName))
            }
            """)
            outputCases.append("case \(publicName)(\(payload).Value)")
            outputReads.append("case \(String(reflecting: passthrough.publicName)): "
                + "return try \(payload).payload.output(_request.arguments, Output.\(publicName))")
            outputEquals.append("if case .\(publicName)(let _left) = lhs, case .\(publicName)(let _right) = rhs { "
                + "return \(payload).payload.isEqual(_left, _right) }")
            everyName.append("associatedtype \(publicName): SwiftTLA.SystemNameMark = \(probe).Kind._Unnamed")
        }
        // Every effect of every member is named once: a type of the member's `_EveryEffect` protocol with a type alias
        // for each name the wiring gives the member. Swift names an effect that it leaves out. A passed-through action
        // is one more alias, which the protocol does not ask for or has a default for.
        let handled = Set(system.handlers.map(\.memberHandle))
        // A member with an `@Outputs` method names its outputs there: Swift checks that its switch covers them.
        let everyEffect = boxes.filter { !handled.contains($0.handle) }.map { member in
            let names = system.wires.filter { $0.senderHandle == member.handle }.map(\.effect)
                + system.passthroughs.filter { $0.memberHandle == member.handle }.map(\.name)
                + system.ignored.filter { $0.memberHandle == member.handle }.flatMap(\.effects)
            return """
            /// Every effect of `\(member.handle)` is wired, passed through or ignored.
            private enum \(name("_EveryEffectOf_" + member.handle)): \(member.machine).SystemEffects._EveryEffect {
                \(names.map { "typealias \(name($0)) = SwiftTLA.SystemNamed" }.joined(separator: "\n"))
            }
            """
        }

        var ownProperties = system.claims.map(\.name)
        let overfill = !system.wires.isEmpty || !inFlightHandlers(system).isEmpty || !sendTargets(system).isEmpty
        if overfill { ownProperties.append(SystemFormalNames.overfillCheckName) }
        let propertyCases = ownProperties.map { "case \(name($0))" }
            + boxes.map { "case \(name($0.handle))(\($0.machine).Property)" }

        // A member built with arguments takes its Configuration from the system's: each argument is a field of the
        // member's Configuration, and Swift checks the labels against it.
        let memberConfigurations = Dictionary(uniqueKeysWithValues: system.members.compactMap { member in
            member.configuration.map { arguments in
                (member.handle, "configuration: { _configuration in \(member.typeName).Configuration("
                    + arguments.map { argument in
                        let value = switch argument.value {
                        case .field(let field): "_configuration.\(name(field))"
                        case .literal(let literal): literal
                        }
                        return "\(argument.label): \(value)"
                    }.joined(separator: ", ") + ") },")
            }
        })
        let members = boxes.map { member in
            let role = name(member.handle), inside = name(WiredSystemSyntax.insideCaseName(member.handle))
            return """
            SwiftTLA.SystemMember(\(member.machine).self, role: \(String(reflecting: member.handle)),
                \(memberConfigurations[member.handle] ?? "")\(peers.contains(member.handle) ? "linked: true," : "")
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
        // The author's struct: the own part's, with its own state, or a new one; then each member at its state.
        // A system with a configuration is built with the loading init, which sets its fields and its members.
        let configured = !system.configuration.isEmpty
        let memberLoads = boxes.enumerated().filter { $0.element.handle != ownRole }.map { position, member in
            (handle: member.handle, value: "try _models.model(\(position), as: \(member.machine).self)")
        }
        let start = configured
            ? "\(typeName)(_swiftTLASystemLoading: try _models._configuration(as: Configuration.self)"
                + memberLoads.map { ", \($0.handle): \($0.value)" }.joined() + ")"
            : system.own == nil ? "\(typeName)()" : "try _models.model(0, as: \(typeName).\(ownMachineName).self)"
        let loads = configured ? [] : memberLoads.map { "_system.\(name(storage($0.handle))) = \($0.value)" }
        let configurationType = configured ? """
            /// The model's own configuration: its `let` fields without a value, from which it builds its members.
            public struct Configuration: SwiftTLA.GeneratedModelConfiguration {
                \(system.configuration.map { "public let \(name($0.name)): \($0.type)" }.joined(separator: "\n"))
                public init(\(system.configuration.map { "\(name($0.name)): \($0.type)" }.joined(separator: ", "))) {
                    \(system.configuration.map { "self.\(name($0.name)) = \(name($0.name))" }.joined(separator: "\n"))
                }
                public static var modelCompilationIdentity: SwiftTLA.TLAValue.StringLiteralType? { nil }
                public static var fieldIdentities: [PartialKeyPath<Self>: SwiftTLA.GeneratedModelFieldIdentity] { [:] }
                /// A model with members has no TLA+ export yet, so its configuration has no formal parameters.
                public func formalParameters() throws -> SwiftTLA.TLAStateProjection { try .init(validating: []) }
            }

            """ : ""
        // The own part's actions and effects, as a `Wire` with an own end names them.
        let ownTypes = system.own == nil ? "" : """
            public typealias OwnAction = \(typeName).\(ownMachineName).Action
            public typealias OwnEffect = \(typeName).\(ownMachineName).SystemEffects.Effect
            """
        // A step of an own action runs the author's method on the whole struct, with each box's requests marked with
        // the box's number plus one, and stores each box back from the struct it leaves.
        let marks = boxes.enumerated().map { position, member in
            let mark = "SwiftTLA.SystemRequestMarks.mark(_base, box: \(position))"
            return member.handle == ownRole ? "_system = \(member.machine)._systemRequesting(_system, as: \(mark))"
                : "_system.\(name(storage(member.handle))) = \(member.machine)._systemRequesting("
                    + "_system.\(name(storage(member.handle))), as: \(mark))"
        }
        let stores = boxes.enumerated().map { position, member in
            "try _models.stored(\(position), as: \(member.machine).self, _model"
                + (member.handle == ownRole ? ")" : ".\(name(storage(member.handle))))")
        }
        let performs = zip(system.own?.actions ?? [], system.own?.actionLabels ?? []).map { action, labels in
            let values = labels.indices.map { "_\($0)" }
            let pattern = values.isEmpty ? "" : "(" + values.map { "let " + $0 }.joined(separator: ", ") + ")"
            let arguments = zip(labels, values).map { label, value in label.map { "\($0): \(value)" } ?? value }
            return "case .\(name(action))\(pattern): try SwiftTLA._authoredStep(_model.\(name(action))("
                + arguments.joined(separator: ", ") + "))"
        }
        let ownAction = system.own == nil ? "Never" : "OwnAction"
        // A tuple of values is not `Equatable`: each case compares its values. An `Output` with no case gets Swift's.
        let outputEquality = outputCases.isEmpty ? "" : "public static func == (lhs: Self, rhs: Self) -> SwiftTLA.TLAValue.BooleanLiteralType {\n"
            + outputEquals.joined(separator: "\n") + "\nreturn false\n}"
        // A model whose outputs are all its own leaves them as its own `@Effects` enum, as a model without members
        // does: a model holding it switches over that enum in its `@Outputs` method.
        let ownOutputsOnly = system.own != nil && system.passthroughs.allSatisfy { $0.memberHandle == ownRole }
        let outputDeclaration = ownOutputsOnly ? """
            public typealias Output = \(typeName).\(ownMachineName).Output

            public static func output(_ _request: SwiftTLA.TransitionEffectObservation) throws -> Output {
                try \(typeName).\(ownMachineName)._liveOutput(_request)
            }
            """ : """
            public enum Output: Equatable, Sendable {
                \(outputCases.joined(separator: "\n"))
                \(outputEquality)
            }

            public static func output(_ _request: SwiftTLA.TransitionEffectObservation) throws -> Output {
                switch SwiftTLA._systemOutputName(_request) {
                \(outputReads.joined(separator: "\n"))
                default: throw SwiftTLA.TransitionEffectError.invalidRequest
                }
            }
            """

        return observed.declarations + configurationType + """
        /// The machine of the system: checked, every order of its members' own steps and of the deliveries on its wires;
        /// run, the order the engine model `SystemScheduling` picks.
        public typealias \(checked) = SwiftTLA.SystemMachine<\(specification)>

        /// The machine of the system, as a model holding it names it.
        public typealias Machine = \(checked)

        /// The system as `SystemMachine` runs it: its members, its wiring and its claims, in the order written.
        public enum \(specification): SwiftTLA.SystemSpecification {
            public typealias Model = \(typeName)
            \(configured ? "public typealias Configuration = \(typeName).Configuration" : "")
            \(ownTypes)

            /// The system's effects, as a model holding it wires, passes through or ignores them: its passed-through
            /// effects, by their public names.
            public enum SystemEffects: SwiftTLA.WiredEffects {
                public struct Effect: Sendable, SwiftTLA.SystemOutputKind {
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
                    public subscript(dynamicMember _: SwiftTLA.TLAValue.StringLiteralType) -> SwiftTLA.SystemNoPayload { SwiftTLA.SystemNoPayload() }
                }
            }

            \(outputProbes.joined(separator: "\n\n"))

            /// What leaves the model, as an application receives it: one case for each own output and each
            /// passed-through output, by its public name, with the output's values (one value is itself, more are a
            /// tuple). A passed-through action is a case whose value is `Never`: no output is one, and a `switch`
            /// leaves it out.
            \(outputDeclaration)

            /// One action for each passed-through action, by its public name, the deliveries of the wires,
            /// and the inside steps of each member. A member's other actions are not the system's.
            public enum Action: Hashable, Sendable, CustomStringConvertible {
                \(actionCases.joined(separator: "\n"))

                /// A passed-through action is shown by its public name and the member's arguments: `record(value: 2)`.
                public var description: SwiftTLA.TLAValue.StringLiteralType {
                    switch self {
                    \(descriptions.joined(separator: "\n"))
                    }
                }
            }

            /// The system's passed-through actions, as a model holding the system names them.
            @dynamicMemberLookup
            public struct SystemActions: Sendable {
                public init() {}
                \(entries.joined(separator: "\n"))
                public subscript(dynamicMember _: SwiftTLA.TLAValue.StringLiteralType) -> SwiftTLA.SystemNoAction { SwiftTLA.SystemNoAction() }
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
            public static let handlers: [SwiftTLA.SystemHandler<\(specification)>] = [\(list(handlers))]

            public static let passthroughs: [SwiftTLA.SystemPassthrough<\(specification)>] = [\(list(passthroughs))]

            \(everyEffect.joined(separator: "\n\n"))

            public static let claims: [SwiftTLA.SystemClaim<\(specification)>] = [\(list(claims))]

            public static var queueOverfill: Property? { \(overfill ? "." + name(SystemFormalNames.overfillCheckName) : "nil") }

            public static func load(_ _models: SwiftTLA.SystemModels) throws -> \(typeName) {
                try SwiftTLA._buildAuthoredModel { () throws -> \(typeName) in
                    var _system = \(start)
                    \(loads.joined(separator: "\n"))
                    \(observed.loads)
                    return _system
                }
            }

            public static func requesting(_ _model: \(typeName), base _base: SwiftTLA.TLAValue.IntegerLiteralType) -> \(typeName) {
                var _system = _model
                \(marks.joined(separator: "\n"))
                \(sendTargets(system).map { "_system._swiftTLASender_\($0.handle) = SwiftTLA.SystemRequestMarks.mark(_base, box: 0)" }.joined(separator: "\n"))
                return _system
            }

            public static func perform(_ _action: \(ownAction), on _model: inout \(typeName)) throws {
                \(performs.isEmpty ? "" : "switch _action {\n" + performs.joined(separator: "\n") + "\n}")
            }

            public static func store(_ _model: \(typeName), into _models: SwiftTLA.SystemModels) throws
                -> [SwiftTLA.SystemMemberState] {
                [\(stores.joined(separator: ",\n"))]
            }
        }
        """
    }

    /// What a claim of the model reads beside its state, and how `load` fills it in: `isIdle` for every model with
    /// members, and `pendingDeliveries`, a list of the generated `Delivery`, for one with wires. Both are read-only.
    /// `pendingDeliveries` and `Delivery` are private: the model's claims read them, and code outside the model cannot.
    /// A struct built for a step, which reads neither, keeps the stored values as they start.
    static func observedMembers(_ system: WiredSystemSyntax.System, typeName: String, machineOf: [String: String])
        -> (declarations: String, loads: String) {
        func name(_ identifier: String) -> String { "`" + identifier + "`" }
        var declarations = """
            /// Whether the model is idle: no message waits on any wire at any depth inside it, and none of its inside
            /// steps (a delivery, or a turn of a member's process) can run. Read in a claim; the machine's `isIdle`
            /// answers the same outside it.
            var isIdle: SwiftTLA.TLAValue.BooleanLiteralType { _swiftTLAIsIdle }
            private var _swiftTLAIsIdle = false

            """
        var loads = "if let _idle = _models._isIdle { _system._swiftTLAIsIdle = _idle }"
        let sends = sendTargets(system)
        guard !system.wires.isEmpty || !inFlightHandlers(system).isEmpty || !sends.isEmpty else { return (declarations, loads) }
        // One case for each wire, in the order written, named after its effect or its `as:` name. A wire to an action
        // with arguments carries the values the receiver's `_DeliveryValues` names.
        var cases: [String] = [], reads: [String] = [], equal: [String] = [], hashes: [String] = []
        var carriesValues = false
        for (index, wire) in system.wires.enumerated() {
            let delivery = name(wire.deliveryName)
            guard wire.actionOwner != nil else {
                cases.append("case \(delivery)")
                reads.append("case \(index): self = .\(delivery)")
                equal.append("case (.\(delivery), .\(delivery)): true")
                hashes.append("case .\(delivery): hasher.combine(\(index))")
                continue
            }
            carriesValues = true
            let values = (machineOf[wire.receiverHandle] ?? wire.receiverHandle) + "._DeliveryValues"
            cases.append("case \(delivery)(\(values).\(name(wire.action)))")
            reads.append("case \(index): self = try .\(delivery)(\(values)._decode_\(wire.action)(_message.arguments))")
            equal.append("case (.\(delivery)(let _left), .\(delivery)(let _right)): _left == _right")
            hashes.append("case .\(delivery): hasher.combine(\(index))")
        }
        // An output waiting for an `@Outputs` method, after the written wires. It names the member, not the output.
        for (offset, handler) in inFlightHandlers(system).enumerated() {
            let delivery = name(handler.memberHandle + "Output"), index = system.wires.count + offset
            cases.append("case \(delivery)")
            reads.append("case \(index): self = .\(delivery)")
            equal.append("case (.\(delivery), .\(delivery)): true")
            hashes.append("case .\(delivery): hasher.combine(\(index))")
        }
        // A message sent through a `@Linked` member's door, after the `@Outputs` wires. It names the member.
        for (offset, member) in sends.enumerated() {
            let delivery = name("sentTo_" + member.handle)
            let index = system.wires.count + inFlightHandlers(system).count + offset
            cases.append("case \(delivery)")
            reads.append("case \(index): self = .\(delivery)")
            equal.append("case (.\(delivery), .\(delivery)): true")
            hashes.append("case .\(delivery): hasher.combine(\(index))")
        }
        // A tuple of values is not `Hashable`: the conformance compares the values and hashes the case.
        let conformance = !carriesValues ? "" : """

                static func == (lhs: Self, rhs: Self) -> SwiftTLA.TLAValue.BooleanLiteralType {
                    switch (lhs, rhs) {
                    \(equal.joined(separator: "\n"))
                    \(system.wires.count + inFlightHandlers(system).count + sends.count > 1 ? "default: false" : "")
                    }
                }

                func hash(into hasher: inout Swift.Hasher) {
                    switch self {
                    \(hashes.joined(separator: "\n"))
                    }
                }
            """
        declarations += """
            /// A message waiting on one of the model's own wires: one case for each wire, named after its effect or its
            /// `as:` name, with the effect's values.
            private enum Delivery: Hashable, Sendable {
                \(cases.joined(separator: "\n"))

                /// The message `_message` waiting on the wire at `_wire`, in the order the wires are written.
                init(_wire: SwiftTLA.TLAValue.IntegerLiteralType, _ _message: SwiftTLA.TransitionEffectObservation) throws {
                    switch _wire {
                    \(reads.joined(separator: "\n"))
                    default: throw SwiftTLA.SystemMachineError.memberMismatch
                    }
                }\(conformance)
            }

            /// The messages waiting on the model's own wires: wire by wire in the order written, the oldest first on each.
            /// A member's wires are its own: only the member's claims read its `pendingDeliveries`.
            private var pendingDeliveries: [Delivery] { _swiftTLAPendingDeliveries }
            private var _swiftTLAPendingDeliveries: [Delivery] = []

            """
        loads += "\nif let _pending = try _models._pendingDeliveries({ try \(typeName).Delivery(_wire: $0, $1) }) {\n"
            + "    _system._swiftTLAPendingDeliveries = _pending\n}"
        return (declarations, loads)
    }
}
