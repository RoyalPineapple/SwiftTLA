import enum SwiftTLACheckedModel.LinkedWire
import enum SwiftTLAGateCore.Gate
import struct SwiftTLACheckedModel.Model
import enum SwiftTLACheckedModel.Stmt
import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

/// The members `@TLAModel` writes in a model with members: the specification that `SystemMachine` runs.
///
/// The model's own syntax gives the roles, the `@Outputs` methods and the claims. Everything a member declares is named
/// through the member's type (`Phone.Machine.Action`, `Phone.Machine.SystemEffects`, `Phone.Machine.Property`), so Swift
/// resolves it wherever the member is declared. Nothing here reads a member's declaration.
///
/// A model with members is a member of other models: its `Machine` is its `Interleaving`, whose `SystemEffects` are
/// the outputs of its own part.
///
/// A model's own state and `@Action` methods are one more box, the first, with the role `self`: its machine is the
/// `OwnMachine` that the plain pipeline generates from the struct without its members (`ownPart`). Its actions and the
/// effects it requests are passthroughs of that box under their own names. A step of an own action runs the author's
/// method on the whole struct, which may read and call the members: the specification's `requesting`, `perform` and
/// `store` mark, run and store it back.
extension SwiftBackend {
    /// The name of the system's checked machine.
    static let systemMachineName = "Interleaving"
    /// The name of the generated specification type.
    static let systemSpecificationName = "_SwiftTLASystem"
    /// The name of the machine of a model's own part, its box `self`.
    static let ownMachineName = "OwnMachine"

    /// The generated members of `system`, the model `typeName`. `own` is the compiled own part, when it has one: its
    /// members are emitted next to the system's.
    package static func systemMembers(
        _ system: WiredSystemSyntax.System, host: StructDeclSyntax, model: Model?, own: MacroCompilation?, sites: [String: String] = [:]
    ) throws -> [DeclSyntax] {
        let queries = SystemQueries(system, host: host, model: model, own: own)
        let calls = own?.calledOperations ?? [:]
        // An own action that asks `isEnabled` gets its answer from the machine for now: a holder's struct has no
        // in-place answer yet.
        let asking = own.map { own in
            Set(own.methods.compactMap { id, method in
                own.program.behavior.enabledActionDependencies[id]?.isEmpty == false ? method.name : nil
            })
        } ?? []
        // An action that reaches a member reads as choosing nothing in the own part's view, which empties it, but the
        // member, a helper or an `@Outputs(of:)` method it reaches may make a choice: it runs through `_pickInPlace`.
        let reaching = system.own?.memberActions ?? []
        let ownInPlace = own?.surface.authoredStruct?.inPlaceSteps ?? []
        let inPlace = ownInPlace.subtracting(reaching).subtracting(asking)
        let picking = (own?.surface.authoredStruct?.pickingSteps ?? []).union(ownInPlace.intersection(reaching))
            .subtracting(asking)
        // Use the same authored processes as the held turn's parameter type.
        let hasTurnBindings = own.map { SwiftEmitter(model: $0).hasTurnBindings } ?? false
        let source = try systemSource(system, declaration: host, sites: sites, queries: queries, calls: calls,
                                      inPlace: inPlace, picking: picking, compiled: own, hasTurnBindings: hasTurnBindings)
            + linkedModelSource(system, host: host, own: own, inPlace: inPlace, picking: picking, hasTurnBindings: hasTurnBindings)
            + linkedHolderSource(system, host: host, own: own)
            + mostOutputsSource(system, host: host)
            + "\n@_documentation(visibility: internal)\n" + holderFields(system)
        guard let own else {
            let surface = system.holdsOnlyOwned ? SwiftEmitter.noInputStep + "\n" : ""
            return try nativeDeclarations(surface + source)
        }
        guard own.isSystemMember else {
            throw SourceParseDiagnostic(message: "The model's own state cannot be stored as a system member.", source: host.name)
        }
        // A step that uses a member runs only in place, on the whole struct: every turn of such a model must, or its
        // run would stop where a turn cannot be taken.
        let ownedHandles = system.members.filter { !$0.isLinked }.map(\.handle)
        let steps = system.own?.memberSteps ?? []
        let part = try own.ownPart(owning: ownedHandles, memberSteps: steps, memberActions: reaching,
                                   hasKey: system.holdsOnlyOwned || system.holdsOnlyLinked, valueStep: system.holdsOnlyOwned)
        if !steps.isEmpty, let stuck = SwiftEmitter(model: part).turnsNotInPlace().first {
            throw SourceParseDiagnostic(message: "The process of a model whose steps use a member runs each turn on the "
                + "model's struct, and the turn of '\(stuck)' cannot run that way yet, such as a turn that takes a value "
                + "an earlier turn kept or that follows a branch on a step's answer. Such a model cannot be built yet.",
                source: host.name)
        }
        return try members(for: part) + nativeDeclarations(source)
    }

    /// Enumerate the owner's own choices and then each child's typed alternatives.
    /// No choice is made while the loading initializer installs the selected values.
    private static func initialValuesSource(_ system: WiredSystemSyntax.System, owner: String) -> String {
        guard system.holdsOnlyOwned else {
            return "public static var _hasLinkedMembers: \(nativeBoolType) { true }"
        }
        let configuration = system.configuration.isEmpty ? "SwiftTLA.EmptyModelConfiguration" : "Configuration"
        var choices: [String] = []
        var sizes: [String] = []
        if let own = system.own {
            let arguments = own.carriesConfiguration ? "configuration: _configuration" : ""
            let load = system.loadsWholeSystem ? ".map(\\.state)" : ".map { try $0._systemStep().member._systemModel() }"
            choices.append("let _own = try OwnMachine.initialMachines(\(arguments))\(load)")
            sizes.append("_own.count")
        }
        var members: [String] = []
        for (index, member) in system.members.enumerated() {
            if member.isCopies {
                choices.append("try \(member.typeName).Machine._requireOwnedCopyStart(role: \(String(reflecting: member.handle)))")
                members.append("[:]")
                continue
            }
            let arguments = member.configuration?.map { $0.swift(reading: "_configuration") } ?? []
            choices.append("let _part\(index) = try \(member.typeName)._initialValues("
                + "configuration: .init(\(arguments.joined(separator: ", "))))")
            members.append("_part\(index)[_indices[\(sizes.count)]]")
            sizes.append("_part\(index).count")
        }
        let start: String
        if system.loadsWholeSystem {
            let fields = zip(system.members, members).map { ", \($0.handle): \($1)" }.joined()
            let state = system.own == nil ? "" : ", _state: _own[_indices[0]]"
            start = "\(owner)(_swiftTLASystemLoading: _configuration\(state)\(fields))"
        } else {
            let root = system.own == nil ? "\(owner)()" : "_own[_indices[0]]"
            let settings = zip(system.members, members).map { "_root.`_\($0.handle)` = \($1)" }
            start = (["var _root = " + root] + settings + ["return _root"]).joined(separator: "\n")
        }
        let links = system.members.map { "\($0.typeName)._hasLinkedMembers" }.joined(separator: " || ")
        return """
            @_documentation(visibility: internal)
            public static var _hasLinkedMembers: \(nativeBoolType) { \(links) }
            @_documentation(visibility: internal)
            public static func _initialValues(configuration _configuration: \(configuration)) throws -> [Self] {
                \(choices.joined(separator: "\n"))
                return SwiftTLA._initialProduct([\(sizes.joined(separator: ", "))]) { _indices in
                    \(start)
                }
            }
            """
    }

    /// The system's checked entry receives an own action. Pure holders run the
    /// value's typed operation. A linked holder still needs its live wiring.
    private static func performSource(_ system: WiredSystemSyntax.System, owner: String) -> String {
        guard let own = system.own, !own.actions.isEmpty else { return "" }
        if system.holdsOnlyOwned {
            return """
                guard let _request = \(owner)._stepInput(_action) else { throw SwiftTLA.SystemMachineError.memberMismatch }
                try _model.step(_request)
                """
        }
        func name(_ identifier: String) -> String { "`" + identifier + "`" }
        var performs = zip(own.actions, own.actionLabels).map { action, labels in
            let values = labels.indices.map { "_\($0)" }
            let pattern = values.isEmpty ? "" : "(" + values.map { "let " + $0 }.joined(separator: ", ") + ")"
            let arguments = zip(labels, values).map { label, value in label.map { "\($0): \(value)" } ?? value }
            return "case .\(name(action))\(pattern): try SwiftTLA._authoredStep(_model.\(name(action))("
                + arguments.joined(separator: ", ") + "))"
        }
        // The own machine's actions include its process turns. A turn runs on the own machine and is no input.
        if own.hasProcess {
            performs.append("default: throw SwiftTLA.SystemMachineError.memberMismatch")
        }

        return """
            switch _action {
            \(performs.joined(separator: "\n"))
            }
            """
    }

    /// The `@Outputs` methods of the `@Linked` members: each is a wire, since the member's outputs are in flight. An
    /// `@Owned` member's method takes its outputs inside the step that makes them (`SystemHandler`).
    static func inFlightHandlers(_ system: WiredSystemSyntax.System) -> [WiredSystemSyntax.Handler] {
        let linked = Set(system.members.filter(\.isLinked).map(\.handle))
        return system.handlers.filter { linked.contains($0.memberHandle) }
    }

    /// The macro sees checked process calls and injected requirements on the parent.
    /// An external caller supplies its own checked requirement usage.
    private static func linkedDeclarations(_ system: WiredSystemSyntax.System, wires: [WireSource],
                                           layout: LinkedWire.Layout) -> [String] {
        system.members.filter(\.isLinked).map { member in
            let handler = system.handlers.first { $0.memberHandle == member.handle }
            let injected = (layout.sources[member.handle] ?? []).map { $0.caller + "." + $0.requirement }
            let takes = wires.contains { $0.handle == member.handle && !$0.output }
            let reply = handler.map { String(reflecting: $0.method) } ?? "nil"
            let returns = layout.callers.contains(member.handle) ? "_awaits_\(member.handle)" : "false"
            let dropped = (handler?.dropped ?? []).map { String(reflecting: $0) }.joined(separator: ", ")
            var producers = system.sendSites[member.handle] ?? []
            if layout.calls.contains(member.handle) { producers.append("self") }
            let sources = (producers + injected).map { String(reflecting: $0) }.joined(separator: ", ")
            return """
            SwiftTLA.SystemLink(role: \(String(reflecting: member.handle)), producers: [\(sources)], receives: \(takes),
                handler: \(reply), dropped: [\(dropped)], capacity: \(member.capacity), returns: \(returns),
                operations: _operations_\(member.handle))
            """
        }
    }

    private struct WireSource {
        let handle: String
        let box: Int
        let output: Bool
        let copyType: String?
        let delivery: String
        let expression: String
        let condition: String?
    }

    private static func systemSource(_ system: WiredSystemSyntax.System, declaration: StructDeclSyntax,
                                     sites: [String: String], queries: SystemQueries, calls: [String: Set<String>],
                                     inPlace: Set<String>, picking: Set<String>, compiled: MacroCompilation?,
                                     hasTurnBindings: Bool) throws -> String {
        let host = declaration.name
        let typeName = host.text
        let specification = systemSpecificationName, checked = systemMachineName
        func name(_ identifier: String) -> String { "`" + identifier + "`" }
        // Generated code reaches a member through its storage, `_name`: a `@Linked` member's property locks its getter,
        // and an `@Owned` member's property hands the outputs of a call to the model's `@Outputs` method.
        func storage(_ handle: String) -> String { "_" + handle }
        // The boxes: the own part first, then the members, each with the machine that a step of the box runs.
        let ownRole = WiredSystemSyntax.ownRole
        let boxes = (system.own == nil ? [] : [(handle: ownRole, machine: typeName + "." + ownMachineName)])
            + system.members.map { (handle: $0.handle, machine: $0.typeName + ".Machine") }
        let index = Dictionary(uniqueKeysWithValues: boxes.enumerated().map { ($0.element.handle, $0.offset) })
        // A dictionary of copies is one box: its state is every copy's machine, by id.
        let copies = Set(system.members.filter(\.isCopies).map(\.handle))
        let machineOf = Dictionary(uniqueKeysWithValues: boxes.map { ($0.handle, $0.machine) })

        // A parent with only handlers still sends. Give it a distinct request mark after the last stored box.
        let parent = index[ownRole] ?? boxes.count
        func position(_ handle: String) throws -> Int {
            guard let box = index[handle] else {
                throw SourceParseDiagnostic(message: "No member named '\(handle)' owns this route.", source: host)
            }
            return box
        }
        var wires: [WireSource] = []
        func addWire(_ handle: String, _ delivery: String, output: Bool, condition: String? = nil,
                     constructor: (Int) -> String) throws {
            let box = try position(handle)
            let copy = system.members.first(where: { $0.handle == handle && $0.isCopies })
            let expression = constructor(box)
            let bound = copy.map { "SwiftTLA.SystemWire.copies(\($0.typeName).self) { _id in \(expression) }" }
            wires.append(WireSource(handle: handle, box: box, output: output, copyType: copy?.typeName, delivery: delivery,
                                    expression: bound ?? expression, condition: condition))
        }
        // An `@Owned` member's `@Outputs` method runs inside the step that makes the output: no wire, no queue.
        let linkedHandles = Set(system.members.filter(\.isLinked).map(\.handle))
        let handlers = try system.handlers.filter {
            !linkedHandles.contains($0.memberHandle)
        }.map { handler in
            let sender = machineOf[handler.memberHandle] ?? handler.memberHandle
            let many = copies.contains(handler.memberHandle)
            let source = many ? "copiesFrom" : "from"
            return """
            SwiftTLA.SystemHandler(\(source): \(try position(handler.memberHandle)), \(sender).self,
                handler: { _model, _output\(many ? ", _id" : "") in
                    try SwiftTLA._authoredStep(_model.\(name(handler.method))(_output\(many ? ", from: _id" : "")))
                },
                dropping: [\(handler.dropped.map { String(reflecting: $0) }.joined(separator: ", "))])
            """
        }
        let links = system.members.filter(\.isLinked)
        let outputs = inFlightHandlers(system)
        let transfers = system.members.flatMap { caller in
            caller.bindings.map {
                LinkedWire.Binding(caller: caller.handle, requirement: $0.label, target: $0.target, use: .sibling)
            }
        }
        let layout = LinkedWire.Layout(members: links.map(\.handle), handlers: outputs.map(\.memberHandle),
            hasOwnSteps: system.own != nil || !system.handlers.isEmpty, bindings: transfers, calls: Set(calls.keys))
        let roles = Dictionary(uniqueKeysWithValues: system.members.map { ($0.handle, $0) })
        // A service may offer both returning and one-way operations. Its
        // capability alone says nothing about which a bound client uses.
        // Follow each actual requirement through forwarded bindings.
        var returnSites: [String] = []
        for role in links + system.requirements {
            let forwarded = try (layout.sources[role.handle] ?? []).map { binding in
                guard let caller = roles[binding.caller] else {
                    throw SourceParseDiagnostic(message: "No caller for this requirement.", source: role.site)
                }
                return (caller.typeName + "." + specification, binding.requirement)
            }
            if role.requiresLink || layout.callers.contains(role.handle) {
                let waits = forwarded.map { "\($0.0)._awaits_\($0.1)" }
                let uses = calls[role.handle] != nil ? "true" : waits.isEmpty ? "false" : waits.joined(separator: " || ")
                returnSites.append("public static var _awaits_\(role.handle): \(nativeBoolType) { \(uses) }")
            }
            let signature = "public static var _operations_\(role.handle): SwiftTLA.SystemLink._Operations?"
            guard let sent = system.sentOperations[role.handle] ?? [] else {
                returnSites.append("\(signature) { nil }")
                continue
            }
            let direct = sent.union(calls[role.handle] ?? []).sorted().map { String(reflecting: $0) }
            let inherited = forwarded.map { "\($0.0)._operations_\($0.1)" }
            returnSites.append("""
                \(signature) {
                    SwiftTLA.SystemLink._operations(\(role.typeName).Machine.self,
                        direct: [\(direct.joined(separator: ", "))], forwarding: [\(inherited.joined(separator: ", "))])
                }
                """)
        }
        for wire in layout.wires {
            let handle = wire.role
            guard let member = roles[handle] else {
                throw SourceParseDiagnostic(message: "The linked wire has no member '\(handle)'.", source: host)
            }
            let many = member.isCopies
            let delivery = SystemFormalNames.deliveryStepName(from: handle, effect: "outputs")
            switch wire {
            case .output:
                guard let handler = outputs.first(where: { $0.memberHandle == handle }) else {
                    throw SourceParseDiagnostic(message: "No output handler for '\(handle)'.", source: member.site)
                }
                try addWire(handle, delivery, output: true) { box in
                    """
                    SwiftTLA.SystemWire(from: \(box), \(member.typeName).Machine.self,
                        handler: { _model, _output in
                            try SwiftTLA._authoredStep(_model.\(name(handler.method))(_output\(many ? ", from: _id" : "")))
                        },
                        dropping: [\(handler.dropped.map { String(reflecting: $0) }.joined(separator: ", "))],
                        capacity: \(member.capacity), delivery: .\(name(delivery))\(many ? "(_id)" : ""))
                    """
                }
            case .input:
                let receive = SystemFormalNames.deliveryStepName(from: ownRole, effect: "_send_" + handle)
                try addWire(handle, receive, output: false) { box in
                    """
                    SwiftTLA.SystemWire(sendingTo: \(box), \(member.typeName).Machine.self, from: \(parent),
                        role: \(String(reflecting: handle)), capacity: \(member.capacity),
                        \(many ? "copy: _id, " : "")delivery: .\(name(receive))\(many ? "(_id)" : ""))
                    """
                }
            case .reply:
                try addWire(handle, delivery, output: true, condition: "_awaits_\(handle)") { box in
                    """
                    SwiftTLA.SystemWire<\(specification)>(
                        returningFrom: \(box), capacity: \(member.capacity), delivery: .\(name(delivery)))
                    """
                }
            }
        }
        // The most each own step can send on each link, by link: the gate counts it from the step's carried body
        // (`Model._swiftTLAMostSends`), and the checker waits for that much room before the step, as the linked actor
        // and the export do. A linked member's outputs are taken by the gate's step `$member.outputs`.
        // The same models the macro gives `_swiftTLAMostSends`.
        let sendsOnLinks = system.members.contains(where: \.isLinked) || !system.requirements.isEmpty
        let turns = compiled?.insideTurnActions ?? []
        var mostSends: [String] = []
        for action in sendsOnLinks ? system.own?.actions ?? [] : [] {
            mostSends.append("if case .\(name(WiredSystemSyntax.inputCaseName(action))) = _action { "
                + "return SwiftTLA._gateMostSends(Model._swiftTLAMostSends, \(String(reflecting: action))) }")
        }
        // An owned member's output handler can send on a link from an own turn. Even a quiet branch waits for room.
        // The gate counts the author's method on the whole model. The own box sees an empty body.
        if sendsOnLinks, let own = system.own, !own.memberSteps.isEmpty {
            let inside = name(WiredSystemSyntax.insideCaseName(ownRole))
            for turn in turns {
                guard let step = compiled?.methods[turn.compiledAction]?.name, own.memberSteps.contains(step) else { continue }
                mostSends.append("if case .\(inside)(.\(turn.swiftIdentifier)) = _action { "
                    + "return SwiftTLA._gateMostSends(Model._swiftTLAMostSends, \(String(reflecting: step))) }")
            }
        }
        for wire in wires where wire.output && sendsOnLinks && outputs.contains(where: { $0.memberHandle == wire.handle }) {
            mostSends.append("if case .\(name(wire.delivery)) = _action { "
                + "return SwiftTLA._gateMostSends(Model._swiftTLAMostSends, \(String(reflecting: "$" + wire.handle + ".outputs"))) }")
        }
        let mostSendsSource = mostSends.isEmpty ? "" : """
            public static func _mostSends(_ _action: Action) -> [SwiftTLA.TLAValue.StringLiteralType: SwiftTLA.TLAValue.IntegerLiteralType]? {
                \(mostSends.joined(separator: "\n"))
                return nil
            }
            """
        var actionCases: [String] = [], descriptions: [String] = []
        for wire in wires {
            let delivery = wire.delivery
            if let type = wire.copyType {
                actionCases.append("case \(name(delivery))(SwiftTLA.MemberID<\(type)>)")
                descriptions.append("case .\(name(delivery))(let id): \"\(delivery)(\\(id))\"")
            } else {
                actionCases.append("case \(name(delivery))")
                descriptions.append("case .\(name(delivery)): \(String(reflecting: delivery))")
            }
        }
        let wireList = list(wires.map { wire in
            wire.condition.map { "\($0) ? \(wire.expression) : nil" } ?? wire.expression
        })
        let wireArray = wires.contains { $0.condition != nil }
            ? "([\(wireList)] as [SwiftTLA.SystemWire<\(specification)>?]).compactMap { $0 }"
            : "[\(wireList)]"
        let observed = observedMembers(typeName: typeName, wires: wires)

        // A passthrough line is the system's action `_input_name(member's action)`. Swift tells what the line names
        // from the member's `SystemActions` entry: an action (a value), an action with arguments (a call that takes
        // them) or neither (an effect). The system's own `SystemActions` lift each entry into the system's `Action`, so
        // the name means the same to a model holding the system, and the system's `Action` declares the entry's value.
        // The inside steps of a box, under its role. A box of `@Action` steps has none.
        for box in boxes {
            let inside = WiredSystemSyntax.insideCaseName(box.handle)
            if copies.contains(box.handle) {
                actionCases.append("case \(name(inside))(SwiftTLA.MemberID<\(box.machine).SystemModel>, \(box.machine).Action)")
                descriptions.append("case .\(name(inside))(let id, let action): \"\(inside)[\\(id)](\\(action))\"")
            } else {
                actionCases.append("case \(name(inside))(\(box.machine).Action)")
                descriptions.append("case .\(name(inside))(let action): \"\(inside)(\\(action))\"")
            }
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
            SwiftTLA.SystemPassthrough(member: \(try position(passthrough.memberHandle)), \(member).self, \(entry),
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
            nonisolated public enum \(payload): SwiftTLA._SystemOutputPayloadProbe {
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
            let names = system.passthroughs.filter { $0.memberHandle == member.handle }.map(\.name)
            return """
            /// Every effect of `\(member.handle)` is taken: by a method that handles its outputs, or as an output of the model's own.
            private enum \(name("_EveryEffectOf_" + member.handle)): \(member.machine).SystemEffects._EveryEffect {
                \(names.map { "typealias \(name($0)) = SwiftTLA.SystemNamed" }.joined(separator: "\n"))
            }
            """
        }

        var ownProperties = system.claims.map { claim in
            if case .refinement(_, _, _, let formalName) = claim.kind { return formalName }
            return claim.name
        }
        // A model with a queue has the built-in queue claims.
        let queued = !wires.isEmpty
        if queued { ownProperties += [SystemFormalNames.overfillCheckName, SystemFormalNames.unacceptedCheckName] }
        let propertyCases = ownProperties.map { "case \(name($0))" }
            + boxes.map { "case \(name($0.handle))(\($0.machine).Property)" }

        // A member built with arguments takes its Configuration from the system's: each argument is a field of the
        // member's Configuration, and Swift checks the labels against it.
        var memberConfigurations = Dictionary(uniqueKeysWithValues: system.members.compactMap { member in
            member.configuration.map { arguments in
                (member.handle, "configuration: { _configuration in \(member.typeName).Configuration("
                    + arguments.map { $0.swift(reading: "_configuration") }.joined(separator: ", ") + ") },")
            }
        })
        if system.own?.carriesConfiguration == true {
            memberConfigurations[ownRole] = "configuration: { (_configuration: Configuration) in _configuration },"
        }
        let members = boxes.map { member in
            let role = name(member.handle), inside = name(WiredSystemSyntax.insideCaseName(member.handle))
            if let copy = roles[member.handle], copy.isCopies {
                // Use the same per-requirement answer as the reply wires, including calls through procedures
                // and forwarded bindings. The service may also have callers that never await it.
                let waits = copy.bindings.map { "\(copy.typeName).\(specification)._awaits_\($0.label)" }
                return """
                SwiftTLA.SystemMember(copiesOf: \(member.machine).self, role: \(String(reflecting: member.handle)),
                    linked: \(copy.isLinked), awaitsSuppliedLink: \(waits.isEmpty ? "false" : waits.joined(separator: " || ")),
                    action: Action.\(inside),
                    memberAction: { action in
                        guard case .\(inside)(let id, let value) = action else { return nil }
                        return (id, value)
                    }, property: Property.\(role))
                """
            }
            return """
            SwiftTLA.SystemMember(\(member.machine).self, role: \(String(reflecting: member.handle)),
                \(memberConfigurations[member.handle] ?? "")\(linkedHandles.contains(member.handle) ? "linked: true," : "")
                action: Action.\(inside),
                memberAction: { action in
                    guard case .\(inside)(let memberAction) = action else { return nil }
                    return memberAction
                },
                property: Property.\(role))
            """
        }
        let outputSites = try system.handlers.map { handler in
            let sender = machineOf[handler.memberHandle] ?? handler.memberHandle
            if copies.contains(handler.memberHandle) {
                return """
                SwiftTLA.SystemOutputSite(copiesFrom: \(try position(handler.memberHandle)), \(sender).self,
                    method: \(String(reflecting: handler.method)), location: \(sites[handler.memberHandle] ?? "nil"),
                    handler: { _model, _output, _id in try SwiftTLA._authoredStep(_model.\(name(handler.method))(_output, from: _id)) })
                """
            }
            return """
            SwiftTLA.SystemOutputSite(from: \(try position(handler.memberHandle)), \(sender).self,
                method: \(String(reflecting: handler.method)), location: \(sites[handler.memberHandle] ?? "nil"),
                handler: { _model, _output in try SwiftTLA._authoredStep(_model.\(name(handler.method))(_output)) })
            """
        }
        let insideActions = boxes.enumerated().map { position, box in
            let inside = name(WiredSystemSyntax.insideCaseName(box.handle))
            let copy = copies.contains(box.handle) ? "_, " : ""
            return "if case .\(inside)(\(copy)let value) = action { return (\(position), value) }"
        }
        let claims = system.claims.enumerated().map { index, claim in
            let kind: String
            switch claim.kind {
            case .invariant:
                return ".invariant(.\(name(claim.name)), name: \(String(reflecting: claim.formalName)), "
                    + "swiftName: \(String(reflecting: claim.name))) { Self._readInvariant\(index)($0) }"
            case .reachable: kind = "reachable"
            case .temporal: kind = "temporal"
            case .marked(let word, _, perId: true):
                return ".temporal(.\(name(claim.name)), name: \(String(reflecting: claim.name)), "
                    + "eachId: { .\(word)($0) }) { $0.\(name(claim.name)) }"
            case .marked(let word, let source, perId: false):
                let start = source.map { "$0.\(name($0)), " } ?? ""
                return ".temporal(.\(name(claim.name)), name: \(String(reflecting: claim.name))) "
                    + "{ .\(word)(\(start)$0.\(name(claim.name))) }"
            case .refinement(let target, let behavior, let roles, let formalName):
                let fields = roles.keys.sorted().map { "\(String(reflecting: $0)): \(String(reflecting: roles[$0]!))" }
                let dictionary = fields.isEmpty ? "[:]" : "[" + fields.joined(separator: ", ") + "]"
                return ".refinement(.\(name(formalName)), name: \(String(reflecting: formalName)), swiftName: \(String(reflecting: claim.name)), "
                    + "target: \(target).Machine.self, "
                    + "behavior: .\(behavior.rawValue), roles: \(dictionary)) { $0.\(name(claim.name)) }"
            }
            return ".\(kind)(.\(name(claim.name)), name: \(String(reflecting: claim.name))) { $0.\(name(claim.name)) }"
        }
        func list(_ entries: [String]) -> String { entries.isEmpty ? "" : "\n" + entries.joined(separator: ",\n") + "\n" }
        // The author's struct: the own part's, with its own state, or a new one; then each member at its state.
        // A system with a configuration is built with the loading init, which sets its fields and its members.
        let configured = !system.configuration.isEmpty
        let memberLoads = boxes.enumerated().filter { $0.element.handle != ownRole }.map { position, member in
            var value = copies.contains(member.handle)
                ? "try _models.copies(\(position), as: \(member.machine).self)"
                : "try _models.model(\(position), as: \(member.machine).self)"
            if linkedHandles.contains(member.handle) {
                let storage = copies.contains(member.handle) ? "LinkedCopies" : "LinkedDoor"
                value = "SwiftTLA.\(storage)(\(value), role: \(String(reflecting: member.handle)))"
            }
            return (handle: member.handle, value: value)
        }
        let start = system.loadsWholeSystem
            ? "\(typeName)(_swiftTLASystemLoading: try _models._configuration(as: Configuration.self)"
                + (system.own == nil ? "" : ", _state: try _models._ownMachine(as: \(typeName).\(ownMachineName).self).state")
                + memberLoads.map { ", \($0.handle): \($0.value)" }.joined() + ")"
            : system.own == nil ? "\(typeName)()" : "try _models.model(0, as: \(typeName).\(ownMachineName).self)"
        let loads = system.loadsWholeSystem ? [] : memberLoads.map { "_system.\(name(storage($0.handle))) = \($0.value)" }
        let parameters = system.configuration.map { field in
            "SwiftTLA._systemParameter(\(String(reflecting: field.name)), self.\(name(field.name)))"
        }
        let projection = system.configuration.map { "\($0.name): model.\(name($0.name))" }.joined(separator: ", ")
        let refinementConfiguration = configured ? """
            public static func _refinementConfiguration(of model: Model) -> Configuration {
                Configuration(\(projection))
            }
            """ : ""
        let startConfiguration = configured ? "Configuration" : "SwiftTLA.EmptyModelConfiguration"
        let ownedStarts = system.holdsOnlyOwned ? """
            public static func _ownedInitialValues(configuration: \(startConfiguration)) throws -> [Model] {
                try Model._initialValues(configuration: configuration)
            }
            """ : ""
        let configurationType = configured ? """
            /// The model's own configuration: its `let` fields without a value, from which it builds its members.
            public struct Configuration: SwiftTLA.GeneratedModelConfiguration {
                \(system.configuration.map { "public let \(name($0.name)): \($0.type)" }.joined(separator: "\n"))
                public init(\(system.configuration.map { "\(name($0.name)): \($0.type)" }.joined(separator: ", "))) {
                    \(system.configuration.map { "self.\(name($0.name)) = \(name($0.name))" }.joined(separator: "\n"))
                }
                public static var modelCompilationIdentity: SwiftTLA.TLAValue.StringLiteralType? { nil }
                public static var fieldIdentities: [PartialKeyPath<Self>: SwiftTLA.GeneratedModelFieldIdentity] { [:] }
                public func formalParameters() throws -> SwiftTLA.TLAStateProjection {
                    try SwiftTLA._nativeFormalProjection([\(parameters.joined(separator: ",\n"))])
                }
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
            if copies.contains(member.handle) {
                if linkedHandles.contains(member.handle) {
                    return "_system._\(member.handle)._mark(SwiftTLA.SystemRequestMarks.mark(_base, box: \(parent)))"
                }
                return "_system._swiftTLAMark_\(member.handle) = \(mark)\n"
                    + "_system.\(name(storage(member.handle))) = SwiftTLA._systemRequestingCopies("
                    + "_system.\(name(storage(member.handle))), as: \(member.machine).self, base: \(mark))"
            }
            if linkedHandles.contains(member.handle) {
                let storage = "_system._\(member.handle)"
                return "\(storage) = \(storage)._requesting(\(mark), sender: SwiftTLA.SystemRequestMarks.mark(_base, box: \(parent)))"
            }
            return member.handle == ownRole ? "_system = \(member.machine)._systemRequesting(_system, as: \(mark))"
                : "_system.\(name(storage(member.handle))) = \(member.machine)._systemRequesting("
                    + "_system.\(name(storage(member.handle))), as: \(mark))"
        }
        let requirementMarks = system.requirements.map { member in
            let field = "_system._\(member.handle)"
            return "\(field) = \(field)._requesting(0, sender: SwiftTLA.SystemRequestMarks.mark(_base, box: \(parent)))"
        }
        let requirements = system.requirements.map { String(reflecting: $0.handle) }
        let bindings = try layout.bindings.map { link in
            let box = try position(link.caller)
            return "SwiftTLA.SystemLinkReference(box: \(box), requirement: \(String(reflecting: link.requirement)), "
                + "target: \(String(reflecting: link.target)))"
        }
        let stores = boxes.enumerated().map { position, member in
            copies.contains(member.handle)
                ? "try _models.storedCopies(\(position), as: \(member.machine).self, _model.\(name(storage(member.handle))), bindings: _bindings)"
                : "try _models.stored(\(position), as: \(member.machine).self, _model"
                + (member.handle == ownRole ? ")" : ".\(name(storage(member.handle))))")
        }
        let ownAction = system.own == nil ? "Never" : "OwnAction"
        // A tuple of values is not `Equatable`: each case compares its values. An `Output` with no case gets Swift's.
        let outputEquality = outputCases.isEmpty ? "" : "public static func == (lhs: Self, rhs: Self) -> SwiftTLA.TLAValue.BooleanLiteralType {\n"
            + outputEquals.joined(separator: "\n") + "\nreturn false\n}"
        // A model whose outputs are all its own leaves them as its own `@Outputs` enum, as a model without members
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

        // The `_modify` accessor of an `@Owned` member's property calls this method right after a call into the member
        // returns: the model's `@Outputs` method takes each output of the call, in order, before the caller's next line.
        // The accessor cannot throw: an error of the method fails the step once the author's method returns.
        let ownedTakes = system.members.filter { !$0.isLinked }.map { member in
            if member.isCopies { return copiesTakes(member, handler: system.handlers.first { $0.memberHandle == member.handle }) }
            guard let handler = system.handlers.first(where: { $0.memberHandle == member.handle }) else {
                return """
                private mutating func _swiftTLATakeOutputs_\(member.handle)() { SwiftTLA._dropOwnedOutputs(&_\(member.handle)) }
                """
            }
            // What the member said is on the member, typed: each goes to the author's method as it is.
            let outbox = "_\(member.handle)._swiftTLAOutputs"
            let take = """
                SwiftTLA._observeTakenOutput(_output, of: \(outbox), requester: _\(member.handle)._swiftTLARequester)
                do {
                    try SwiftTLA._authoredStep(\(name(handler.method))(_output))
                } catch {
                    SwiftTLA._failOwnedOutputs(error)
                }
                """
            return """
            // One output, the common case, comes off the end of the outbox, which keeps its buffer. More are moved
            // out, not copied, so emptying them allocates nothing, and their buffer goes back to the member for its
            // next step unless the method made the member say more.
            private mutating func _swiftTLATakeOutputs_\(member.handle)() {
                guard !\(outbox)._said.isEmpty else { return }
                if \(outbox)._said.count == 1 {
                    let _output = \(outbox)._said.removeLast()
                    \(take)
                    return
                }
                var _said = \(outbox)._said
                \(outbox)._said = []
                for _output in _said {
                    \(take)
                }
                _said.removeAll(keepingCapacity: true)
                if \(outbox)._said.isEmpty { \(outbox)._said = _said }
            }
            """
        }.joined(separator: "\n")

        return observed.declarations + configurationType + ownedTakes + "\n" + """
        /// The machine of the system: checked, every order of its members' own steps and of the deliveries on its wires;
        /// run, the order the engine model `SystemScheduling` picks.
        public typealias \(checked) = SwiftTLA.SystemMachine<\(specification)>

        /// The machine of the system, as a model holding it names it.
        public typealias Machine = \(checked)

        \(queries.owner)
        \(initialValuesSource(system, owner: typeName))

        public enum \(specification): SwiftTLA.SystemSpecification, \(queries.conformances) {
            \(queries.specification)
            public typealias Model = \(typeName)
            public static var _hasLinkedMembers: \(nativeBoolType) { Model._hasLinkedMembers }
            \(mostSendsSource)
            public typealias Gateway = any \(typeName).Services
            \(configured ? "public typealias Configuration = \(typeName).Configuration" : "")
            \(refinementConfiguration)
            \(ownedStarts)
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
                nonisolated public struct _Payload {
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

            \(returnSites.joined(separator: "\n"))
            public static var _requirements: [String] { [\(list(requirements))] }
            \(wholeTurns(system, turns: turns, hasTurnBindings: hasTurnBindings))
            public static var _bindings: [SwiftTLA.SystemLinkReference] { [\(list(bindings))] }
            public static var _links: [SwiftTLA.SystemLink] {
                [\(list(linkedDeclarations(system, wires: wires, layout: layout)))]
            }
            public static var _outputSites: [SwiftTLA.SystemOutputSite<Self>] { [\(list(outputSites))] }

            public static func _insideAction(_ action: Action) -> (SwiftTLA.TLAValue.IntegerLiteralType, any Swift.Hashable & Swift.Sendable)? {
                \(insideActions.joined(separator: "\n"))
                return nil
            }

            public static let wires: [SwiftTLA.SystemWire<\(specification)>] = \(wireArray)
            public static let handlers: [SwiftTLA.SystemHandler<\(specification)>] = [\(list(handlers))]
            public static var ownedOutputGraph: SwiftTLA.OwnedOutputGraph { \(typeName)._swiftTLAOutputGraph }
            public static var _valueSymmetry: SwiftTLA.ValueSymmetryRecord? { \(typeName)._swiftTLAValueSymmetry }

            public static let passthroughs: [SwiftTLA.SystemPassthrough<\(specification)>] = [\(list(passthroughs))]

            \(everyEffect.joined(separator: "\n\n"))

            public static let claims: [SwiftTLA.SystemClaim<\(specification)>] = [\(list(claims))]

            public static var queueOverfill: Property? { \(queued ? "." + name(SystemFormalNames.overfillCheckName) : "nil") }
            public static var unacceptedMessage: Property? { \(queued ? "." + name(SystemFormalNames.unacceptedCheckName) : "nil") }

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
                \((marks + requirementMarks).joined(separator: "\n"))
                return _system
            }

            \(saysOwnOutputs(system) ? """
            public static func _said(_ _model: inout \(typeName)) -> (requester: Int, said: [SwiftTLA.TransitionEffectObservation]) {
                defer { _model._swiftTLAOutputs._said.removeAll() }
                return (_model._swiftTLARequester,
                        SwiftTLA._heldOutputs(_model._swiftTLAOutputs))
            }
            """ : "")

            public static func perform(_ _action: \(ownAction), on _model: inout \(typeName)) throws {
                \(performSource(system, owner: typeName))
            }

            public static func store(_ _model: \(typeName), into _models: SwiftTLA.SystemModels) throws
                -> [SwiftTLA.SystemMemberState] {
                [\(stores.joined(separator: ",\n"))]
            }

            \(system.holdsOnlyOwned ? """
                @_documentation(visibility: internal)
                public static var _takesMemberTurns: SwiftTLA.TLAValue.BooleanLiteralType {
                    \((system.members.map { "\($0.typeName).Machine._takesMemberTurns" } + ["false"]).joined(separator: " || "))
                }
                """ : "")
            \(system.holdsOnlyLinked ? """
                @_documentation(visibility: internal)
                public static var _takesMemberTurns: SwiftTLA.TLAValue.BooleanLiteralType { true }
                """ : "")
        }
        """
    }

    /// Whether the model declares its own `@Outputs` enum, so that its own part says things.
    static func saysOwnOutputs(_ system: WiredSystemSyntax.System) -> Bool {
        system.own?.view.memberBlock.members.contains { member in
            member.decl.as(EnumDeclSyntax.self)?.attributes.contains {
                $0.as(AttributeSyntax.self).map(SourceDeclarationTypes.attributeName) == "Outputs"
            } == true
        } == true
    }

    /// What a claim of the model reads beside its state, and how `load` fills it in: `isIdle` for every model with
    /// members, and `pendingDeliveries`, a list of the generated `Delivery`, for one with wires. Both are read-only.
    /// `pendingDeliveries` and `Delivery` are private: the model's claims read them, and code outside the model cannot.
    /// A struct built for a step, which reads neither, keeps the stored values as they start.
    /// What the `_modify` accessor of a dictionary of copies calls: before the access, each copy is marked by its place
    /// among the copies, so a copy added in the same step is marked too; after it, the model's `@Outputs` method takes
    /// each output of each copy, with the copy's id.
    static func copiesTakes(_ member: WiredSystemSyntax.System.Member, handler: WiredSystemSyntax.Handler?) -> String {
        let machine = member.typeName + ".Machine", storage = "_" + member.handle
        let mark = """
            private mutating func _swiftTLAMarkCopies_\(member.handle)() {
                \(storage) = SwiftTLA._systemRequestingCopies(\(storage), as: \(machine).self, base: _swiftTLAMark_\(member.handle))
            }
            """
        guard let handler else {
            return mark + """

                private mutating func _swiftTLATakeOutputs_\(member.handle)() {
                    for _index in \(storage).indices {
                        \(storage).values[_index]._swiftTLAStartCopy()
                        SwiftTLA._dropOwnedOutputs(&\(storage).values[_index])
                    }
                }
                """
        }
        // Each copy's outputs go to the author's method with the copy's id, the copies in the order of their ids.
        return mark + """

            private mutating func _swiftTLATakeOutputs_\(member.handle)() {
                for _id in SwiftTLA._sortedCopyIDs(\(storage).keys) {
                    \(storage)[_id]!._swiftTLAStartCopy()
                    guard !\(storage)[_id]!._swiftTLAOutputs._said.isEmpty else { continue }
                    let _said = \(storage)[_id]!._swiftTLAOutputs._said
                    \(storage)[_id]!._swiftTLAOutputs._said.removeAll(keepingCapacity: true)
                    let _requester = \(storage)[_id]!._swiftTLARequester
                    for _output in _said {
                        SwiftTLA._observeTakenOutput(_output, of: \(storage)[_id]!._swiftTLAOutputs, requester: _requester)
                        do {
                            try SwiftTLA._authoredStep(`\(handler.method)`(_output, from: _id))
                        } catch {
                            SwiftTLA._failOwnedOutputs(error)
                        }
                    }
                }
            }
            """
    }

    private static func observedMembers(typeName: String, wires: [WireSource])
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
        guard !wires.isEmpty else { return (declarations, loads) }
        var cases: [String] = [], reads: [String] = []
        for wire in wires {
            let delivery = name(wire.output ? wire.handle + "Output" : "sentTo_" + wire.handle)
            let endpoint = "(\(wire.box), \(wire.output))"
            if let copyType = wire.copyType {
                let id = "SwiftTLA.MemberID<\(copyType)>"
                cases.append("case \(delivery)(\(id))")
                reads.append("""
                case \(endpoint):
                    guard let _copy, let id = \(id)(formalValue: _copy) else { throw SwiftTLA.SystemMachineError.memberMismatch }
                    self = .\(delivery)(id)
                """)
            } else {
                cases.append("case \(delivery)")
                reads.append("case \(endpoint): self = .\(delivery)")
            }
        }
        declarations += """
            /// One pending door request or service output, including a directed result.
            private enum Delivery: Hashable, Sendable {
                \(cases.joined(separator: "\n"))

                /// Decode the bound wire directly so optional outboxes cannot shift subsequent endpoints.
                init(_member: SwiftTLA.TLAValue.IntegerLiteralType, _ output: SwiftTLA.TLAValue.BooleanLiteralType,
                     _ _copy: SwiftTLA.TLAValue?) throws {
                    switch (_member, output) {
                    \(reads.joined(separator: "\n"))
                    default: throw SwiftTLA.SystemMachineError.memberMismatch
                    }
                }
            }

            /// The messages in physical wire order, oldest first on each.
            /// A member's wires are its own: only the member's claims read its `pendingDeliveries`.
            private var pendingDeliveries: [Delivery] { _swiftTLAPendingDeliveries }
            private var _swiftTLAPendingDeliveries: [Delivery] = []

            """
        loads += "\nif let _pending = try _models._pendingDeliveries({ try \(typeName).Delivery(_member: $0, $1, $2) }) {\n"
            + "    _system._swiftTLAPendingDeliveries = _pending\n}"
        return (declarations, loads)
    }
}

extension SwiftBackend {
    /// Member access runs the synchronous output handler in the same turn. The own part already
    /// knows how to take a process turn with saved locals and a choice, in the author's struct.
    static func inPlaceStepSource(_ system: WiredSystemSyntax.System, inPlace: Set<String>,
                                  picking: Set<String>, hasTurnBindings: Bool) -> (take: [String], apply: String) {
        func name(_ identifier: String) -> String { "`" + identifier + "`" }
        let first = system.own == nil ? 0 : 1
        let owned = system.members.enumerated().filter { !$0.element.isLinked }
        // A member's turn goes through the member's property, so its outputs reach the `@Outputs(of:)` method; a copy's
        // goes through the dictionary, to the copy the turn names.
        var take = owned.map { offset, member in
            let property = "&_root." + name(member.handle)
            let dispatch = member.isCopies
                ? "SwiftTLA._takeOwnedCopyTurn(_turn, on: \(property)) { try SwiftTLA._takeOwnedTurn(_turn, on: &$0, includeStutters: true) }"
                : "SwiftTLA._takeOwnedTurn(_turn, on: \(property), includeStutters: true)"
            return """
                case \(first + offset):
                    return try SwiftTLA._takeOwnedMove(on: &self, includeStutters: _includeStutters) { _root in
                        try \(dispatch)
                    }
                """
        }
        if system.own?.hasProcess == true {
            if hasTurnBindings {
                take.insert("case 0: return try OwnMachine._heldTake(.init(site: _turn.turn, action: "
                    + "SwiftTLA._boundAction(_turn, as: OwnMachine.Action.self)), on: &self, includeStutters: _includeStutters)", at: 0)
            } else {
                take.insert("case 0: return try OwnMachine._heldTake(_turn.turn, on: &self, includeStutters: _includeStutters)", at: 0)
            }
        }

        // Match the envelope once. Actions that call members must run on the whole holder.
        // The own part's machine models such actions as empty, so never route them through it.
        let actions = system.own?.actions ?? []
        guard !actions.isEmpty else { return (take, "return false") }
        var groups: [String] = []
        func group(_ names: [String], _ body: String) {
            guard !names.isEmpty else { return }
            let matches = names.map { ".\(name(WiredSystemSyntax.inputCaseName($0)))(let _own)" }
            groups.append("case " + matches.joined(separator: ", ") + ":\n" + body)
        }
        let admitted = "guard _admitted || OwnMachine._admits(_own, on: self), let _request = Self._stepInput(_own) else { return false }\n"
        // Value dispatch owns the choice scope, including direct calls and replies.
        // Keep the own-machine adapter only for slow actions that never reach a member.
        let reaching = system.own?.memberActions ?? []
        group(actions.filter { inPlace.contains($0) || picking.contains($0) || reaching.contains($0) }, admitted + """
            return SwiftTLA._stepInPlace {
                    _ = try self.step(_request)
                    return true
                } == true
            """)
        group(actions.filter { !inPlace.contains($0) && !picking.contains($0) && !reaching.contains($0) },
              "return OwnMachine._heldApply(_own, on: &self, admitted: _admitted)")
        return (take, "switch _input {\n" + groups.joined(separator: "\n") + "\ndefault: return false\n}")
    }

    /// One scheduling site can have several bindings. Keep the concrete action
    /// that selected the process instance with its in-place call for replay.
    private static func wholeTurns(_ system: WiredSystemSyntax.System, turns: [GeneratedMachineAPI.Action],
                                   hasTurnBindings: Bool) -> String {
        guard system.own?.memberSteps.isEmpty == false else { return "" }
        let inside = WiredSystemSyntax.insideCaseName(WiredSystemSyntax.ownRole)
        let type = "(@Sendable (Model) -> [SwiftTLA.SystemWholeTurn<\(systemSpecificationName)>])?"
        if hasTurnBindings {
            return """
                public static let _wholeTurns: \(type) = { _model in
                    OwnMachine._boundTurns(on: _model).map { _turn in
                        (.init(site: _turn.site, action: .\(inside)(_turn.action)),
                         { @Sendable _value in try OwnMachine._authoredTurn(_turn.action, on: &_value, includeStutters: false) })
                    }
                }
                """
        }
        let entries = turns.enumerated().map { index, turn in
            let site = index + 1
            return "(.init(site: \(site), action: .\(inside)(.\(turn.swiftIdentifier))), "
                + "{ try OwnMachine._authoredTurn(\(site), on: &$0, includeStutters: false) })"
        }
        return """
            public static let _wholeTurns: \(type) = { _ in
                [
                    \(entries.joined(separator: ",\n"))
                ]
            }
            """
    }

    /// The state of a model of owned members as the export writes it: its own part's fields, from its own machine at
    /// the struct's values, and each owned member's state under its role. A member the composer cannot read is never composed
    /// (`_LinkWiring.owned`).
    static func ownedFormal(_ system: WiredSystemSyntax.System) -> String {
        let formal = system.own?.hasProcess == true ? system.own?.gateCheck.model : nil
        var position = ""
        if let formal, let process = formal.processes.first {
            let field = formal.fields[process.position.index].name
            position = ", position: " + String(reflecting: field.tla ?? field.unescapedSwift)
        }
        // The values its process keeps are the export's variables of the same names; one that may be missing is `None`.
        let locals = (formal?.processes.first?.plan?.locals ?? []).map { local in
            "\(String(reflecting: local.storageName)): \(local.storedAsArray || formal?.fields[local.field.index].type.isOptional == true)"
        }
        let kept = locals.isEmpty ? "" : ", locals: [\(locals.joined(separator: ", "))]"
        let members = system.members.filter { !$0.isLinked }.map { member in
            "SwiftTLA._LinkedFormal.owned(self.`\(member.handle)`, role: \(String(reflecting: member.handle)), in: &_formal)"
        }
        let own = system.own == nil ? "SwiftTLA.TLAValue.record(SwiftTLA.TLARecord([]))"
            : "SwiftTLA._LinkedFormal.record(try? SwiftTLA._heldFormal(OwnMachine.self, self)\(position)\(kept))"
        return """
            \(members.isEmpty ? "return " + own : "var _formal = " + own)
            \(members.joined(separator: "\n"))\(members.isEmpty ? "" : "\nreturn _formal")
            """
    }

    /// The most outputs each of its actions makes, for a holder that owns it and counts the room its `@Outputs(of:)`
    /// method needs (`LinkedSendCount`), on any model that holds members, which the holder cannot tell apart from its
    /// own file: a model without members writes its own
    /// (`ModelExpansion.singleLinkedMembers`). Its owned members' outputs count through their own.
    static func mostOutputsSource(_ system: WiredSystemSyntax.System, host: StructDeclSyntax) -> String {
        guard let own = system.own else { return "" }
        let methods = host.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        let byName = Dictionary(methods.map { ($0.name.text, $0) }, uniquingKeysWith: { first, _ in first })
        let owned = system.members.filter { !$0.isLinked }
        let count = LinkedSendCount(links: [], owned: Dictionary(uniqueKeysWithValues: owned.map { member in
            (member.handle, (type: member.typeName, handler: system.handlers.first { $0.memberHandle == member.handle }
                .flatMap { byName[$0.method] }))
        }), in: host)
        return own.actions.compactMap { action in
            byName[action].map { method in
                "\n@_documentation(visibility: internal)\npublic static var _swiftTLAMostOutputs_\(action): "
                    + "SwiftTLA.TLAValue.IntegerLiteralType { \(count.most(in: method)[0]) }"
            }
        }.joined()
    }

    /// The export's names of the turns of the own process of a model that holds only owned members: each its `@Step`'s.
    /// Its own part is box 0, and the own machine numbers the turns from 1.
    static func ownTurnNames(_ compiled: MacroCompilation?) -> String {
        guard let turns = compiled?.surface.authoredStruct?.processes.flatMap({ $0.plan?.turns ?? [] }),
              !turns.isEmpty else { return "" }
        let cases = turns.enumerated().map { "case \($0.offset + 1): return \(String(reflecting: $0.element.method.tla ?? $0.element.name))" }
        return "if _turn.box == 0 {\nswitch _turn.turn {\n\((cases + ["default: break"]).joined(separator: "\n"))\n}\n}\nreturn "
    }

    /// The name of each member's turn in a holder of owned members, by the member's box: its role, then the member's
    /// own name for the turn (`_ownedTurnName`), as the export writes it.
    static func memberTurnNames(_ system: WiredSystemSyntax.System) -> String {
        let first = system.own == nil ? 0 : 1
        let cases = system.members.enumerated().map { offset, member in
            let role = String(reflecting: member.handle)
            return "case \(first + offset): _turn.name(\(role), SwiftTLA._ownedTurnName(\(member.typeName).self, _turn))"
        }
        return "switch _turn.box {\n" + (cases + ["default: \"\\(_turn)\""]).joined(separator: "\n") + "\n}"
    }

    /// Project the very descriptor that dispatches the turn. No second enumeration
    /// of the model's enabled actions or reconstruction of a member machine.
    private static func ownedActionSource(_ system: WiredSystemSyntax.System, compiled: MacroCompilation?,
                                          hasTurnBindings: Bool) -> String {
        let first = system.own == nil ? 0 : 1
        var cases: [String] = []
        let own = compiled?.insideTurnActions ?? []
        if !own.isEmpty {
            let name = WiredSystemSyntax.insideCaseName(WiredSystemSyntax.ownRole)
            if hasTurnBindings {
                cases.append("case 0: return .`\(name)`(SwiftTLA._boundAction(_turn, as: OwnMachine.Action.self))")
            } else {
                let steps = own.enumerated().map { site, action in
                    "case \(site + 1): return .`\(name)`(.\(action.swiftIdentifier))"
                }
                cases.append("case 0: switch _turn.turn {\n" + (steps + ["default: return nil"]).joined(separator: "\n") + "\n}")
            }
        }
        for (index, member) in system.members.enumerated() {
            let name = WiredSystemSyntax.insideCaseName(member.handle)
            let copied = member.isCopies ? "_turn._copyID(\(member.typeName).self), " : ""
            cases.append("case \(index + first): return SwiftTLA._ownedMemberAction(\(member.typeName).self, _turn)"
                + ".map { .`\(name)`(\(copied)$0) }")
        }
        return """
            @_documentation(visibility: internal)
            public static func _ownedAction(_ _turn: _Turn) -> Machine.Action? {
                switch _turn.box {
                \((cases + ["default: return nil"]).joined(separator: "\n"))
                }
            }
            """
    }

    /// The same declaration order for a fixed list and for a list read from the current value.
    /// A fixed list stops at the first member whose own list changes with its state.
    static func ownedTurnsSource(_ system: WiredSystemSyntax.System, hasTurnBindings: Bool) -> String {
        let first = system.own == nil ? 0 : 1
        let hasCopies = system.members.contains(where: \.isCopies)
        let own = system.own?.hasProcess == true
        var fixed = own ? ["for _turn in OwnMachine._heldTurns { _list.append(_Turn(number: _turn, box: 0, turn: _turn)) }"] : []
        var visits = own ? ["""
            for _turn in OwnMachine._heldTurns {
                try _visit(_Turn(number: _number, box: 0, turn: _turn))
                _number += 1
            }
            """] : []
        if hasTurnBindings {
            visits = ["""
                for _turn in OwnMachine._boundTurns(on: self) {
                    try _visit(_turn.owned(number: _number, box: 0))
                }
                _number += OwnMachine._heldTurns.count
                """]
        }
        for (offset, member) in system.members.enumerated() {
            let storage = "self.`_\(member.handle)`"
            let box = first + offset
            if !hasCopies {
                fixed.append("guard SwiftTLA._appendOwnedTurns(\(member.typeName).self, box: \(box), to: &_list) else { return nil }")
            }
            let value = member.isCopies ? "\(storage)[_id]!" : storage
            let copy = member.isCopies ? "_id" : "nil"
            let visit = "try SwiftTLA._visitOwnedTurns(\(value), box: \(box), copy: \(copy), number: &_number, _visit)"
            visits.append(member.isCopies ? "for _id in SwiftTLA._sortedCopyIDs(\(storage).keys) { \(visit) }" : visit)
        }
        let observations = system.members.enumerated().map { offset, member in
            let field = "&self.`_\(member.handle)`"
            let observe = member.isCopies ? "observeCopies" : "observe"
            return "_enabled.\(observe)(\(field), box: \(first + offset))"
        }
        let list = hasCopies || hasTurnBindings ? "nil" : """
            {
                var _list: [_Turn] = []
                \(fixed.joined(separator: "\n"))
                return _list
            }()
            """
        let cached = hasCopies || hasTurnBindings ? "" : """
            if let _turns = Self._fixedTurns {
                for _turn in _turns { try _visit(_turn) }
                return _turns.count
            }
            """
        return """
            @_documentation(visibility: internal)
            public mutating func _observeOwned(_ _enabled: SwiftTLA._OwnedReadiness) {
                _swiftTLAIsIdle = _enabled.isIdle
                \(observations.joined(separator: "\n"))
            }
            @_documentation(visibility: internal)
            public static let _fixedTurns: [_Turn]? = \(list)
            @_documentation(visibility: internal)
            public func _turns<_E: Error>(_ _visit: (_Turn) throws(_E) -> Void) throws(_E) {
                _ = try _turnSites(_visit)
            }
            @_documentation(visibility: internal)
            public func _turnSites<_E: Error>(_ _visit: (_Turn) throws(_E) -> Void) throws(_E) -> SwiftTLA.TLAValue.IntegerLiteralType {
                \(cached)
                var _number = 1
                \(visits.joined(separator: "\n"))
                return _number - 1
            }
            """
    }

    /// The most each step of a holder of owned members says to its own holder (`OwnedSaidCount`): a case of `_sends`
    /// for each member's turns, by the member's box, an `if case` of `_sends` for each own action, and a case of
    /// `_mostSaid(byAction:)` for each own action, which a model holding this one in place counts with.
    static func ownedSaidSource(_ system: WiredSystemSyntax.System, host: StructDeclSyntax, own compiled: MacroCompilation?,
                                unbounded: String) -> (turns: [String], inputs: [String], actions: [String]) {
        func name(_ identifier: String) -> String { "`" + identifier + "`" }
        let handlers = system.members.map { member in
            (handle: member.handle, type: member.typeName,
             handler: system.handlers.first { $0.memberHandle == member.handle }?.declaration)
        }
        let count = OwnedSaidCount(members: handlers, in: host)
        let first = system.own == nil ? 0 : 1
        let methods = Dictionary(host.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }.map { ($0.name.text, $0) },
                                 uniquingKeysWith: { first, _ in first })
        // Its own process's turns, box 0, numbered as its own machine numbers them, each the author's `@Step` method.
        let ownTurns = (compiled?.insideTurnActions ?? []).enumerated().compactMap { offset, action -> String? in
            guard let method = compiled?.methods[action.compiledAction].flatMap({ methods[$0.name] }) else { return nil }
            return "case \(offset + 1): SwiftTLA.LinkSlots([\(count.most(in: method))])"
        }
        let own = system.own?.hasProcess == true && !ownTurns.isEmpty
            ? ["case 0:\nswitch _turn.turn {\n" + (ownTurns + ["default: \(unbounded)"]).joined(separator: "\n") + "\n}"] : []
        let turns = own + system.members.enumerated().map { offset, member in
            "case \(first + offset): SwiftTLA.LinkSlots([\(count.mostOfTurn(of: member.handle))])"
        }
        var inputs: [String] = [], actions: [String] = []
        for action in system.own?.actions ?? [] {
            guard let method = methods[action] else { continue }
            let most = count.most(in: method)
            inputs.append("if case .\(name(WiredSystemSyntax.inputCaseName(action))) = _input { return SwiftTLA.LinkSlots([\(most)]) }")
            actions.append("case \(String(reflecting: action)): \(most)")
        }
        return (turns, inputs, actions)
    }

    /// One structural walk for every holder. A linked instance owns its state
    /// elsewhere in the composition. Only owned values are part of this key.
    static func holderFields(_ system: WiredSystemSyntax.System) -> String {
        let own = system.own == nil ? system.configuration.map { setting in
            let field = ".`\(setting.name)`"
            return "try _visitor.setting(_left\(field), _right\(field))"
        } : ["try OwnMachine._heldFields(_left, _right, into: &_visitor)"]
        let children = system.members.filter { !$0.isLinked }.map { member in
            let field = ".`\(member.handle)`"
            return "try _visitor.setting(SwiftTLA._ownedIdentity(_left\(field)), SwiftTLA._ownedIdentity(_right\(field)))"
        }
        return """
            public static func _heldFields<_Visitor: SwiftTLA._HeldFieldVisitor>(
                _ _left: Self, _ _right: Self, into _visitor: inout _Visitor
            ) throws {
                \((own + children).joined(separator: "\n"))
            }
            """
    }

    /// How `_compose` declares an owned member: with the links its holder gives it, each label and the holder's link
    /// it is.
    static func ownedWiring(_ member: WiredSystemSyntax.System.Member) -> String {
        "_wiring.owned(self.`\(member.handle)`, role: \(String(reflecting: member.handle))\(ownedGiven(member))) "
            + "{ $1(&$0.`\(member.handle)`) }"
    }

    static func ownedGiven(_ member: WiredSystemSyntax.System.Member) -> String {
        guard !member.bindings.isEmpty else { return "" }
        return ", given: [" + member.bindings.map { "\(String(reflecting: $0.label)): \(String(reflecting: $0.target))" }
            .joined(separator: ", ") + "]"
    }

    /// The fairness conditions of a holder of owned members: its own marks, read from its struct without its members,
    /// then each owned member's process marks on that member's box of the holder's turns (`_ownedMemberFairness`). The
    /// holder's action marks cover its inputs, the system's actions. Its own part, when present, occupies box zero.
    /// A holder without an own part inherits its children's marks starting at box zero.
    static func ownedHolderFairness(_ system: WiredSystemSyntax.System, own compiled: MacroCompilation?) -> String {
        func ownMarks() -> [String]? {
            guard let own = system.own else { return [] }
            let ownChecked = own.gateCheck
            guard let formal = ownChecked.model else { return nil }
            let actions = Dictionary(formal.actions.enumerated().map { ($0.element.name.unescapedSwift, $0.offset) },
                                     uniquingKeysWith: { first, _ in first })
            let turns = (compiled?.insideTurnActions ?? []).map { turn -> Int? in
                guard let method = compiled?.methods[turn.compiledAction] else { return nil }
                return actions[method.name]
            }
            guard turns.allSatisfy({ $0 != nil }), own.hasProcess == !turns.isEmpty else { return nil }
            let inputs = Dictionary(uniqueKeysWithValues: own.actions.map { ($0, ".`\(WiredSystemSyntax.inputCaseName($0))`") })
            return fairnessConditions(of: formal, processes: own.hasProcess ? ownChecked.processes : [],
                                      turns: turns.compactMap { $0 }, inputs: inputs,
                                      turnIs: { "_turn.box == 0 && [\($0)].contains(_turn.turn)" })
        }
        guard let marks = ownMarks() else { return "" }
        // Only a holder with its own part reserves box zero for it.
        let first = system.own == nil ? 0 : 1
        let members = system.members.enumerated().map { offset, member in
            "SwiftTLA._ownedMemberFairness(\\Self.`\(member.handle)`, box: \(first + offset), named: \(String(reflecting: member.handle)))"
        }
        return """
            @_documentation(visibility: internal)
            public static var _linkedFairness: [SwiftTLA._LinkedFairness<Self>]? {
                SwiftTLA._LinkedFairness.all([[\(marks.joined(separator: ",\n"))], \(members.joined(separator: ",\n"))])
            }
            """
    }

    /// A holder's outside inputs are its own actions, wrapped as the system's public cases.
    private static func holderInputs(_ system: WiredSystemSyntax.System) -> String {
        let actions = system.own?.actions ?? []
        let cases = actions.map { action in
            let input = WiredSystemSyntax.inputCaseName(action)
            return "if case .`\(action)` = _own { _visit(Self._linkedInput(.`\(input)`(_own))) }"
        }
        let body = actions.isEmpty ? "" : """
            try OwnMachine._visitActionCandidates(model: .success(self)) { _own in
                \(cases.joined(separator: "\n"))
            }
            """
        return """
            @_documentation(visibility: internal)
            public func _visitLinkedInputs(_ _visit: (_Input) -> ()) throws {
                \(body)
            }
            """
    }

    /// The members of the one model protocol (`_LinkedModel`) on the author's struct of a model that holds only owned
    /// members (`WiredSystemSyntax.System.holdsOnlyOwned`): its inputs are the system's actions, its turns the system's
    /// inside steps, what it says is its own `@Outputs` enum. Each step runs on the value.
    /// A model with owned members sends its outputs to its holder on link 0.
    static func linkedModelSource(_ system: WiredSystemSyntax.System, host: StructDeclSyntax, own compiled: MacroCompilation?,
                                  inPlace: Set<String>, picking: Set<String> = [], hasTurnBindings: Bool) -> String {
        guard system.holdsOnlyOwned else { return "" }
        let claims = ownedHolderAnswers(
            of: host, own: system.own?.view, members: system.members.map { ($0.handle, $0.typeName) })
        let fairness = ownedHolderFairness(system, own: compiled)
        let unbounded = "SwiftTLA.LinkSlots([SwiftTLA._unboundedSaid])"
        let cases = inPlaceStepSource(system, inPlace: inPlace, picking: picking, hasTurnBindings: hasTurnBindings)
        // Member declarations may live in other modules. Their generated facts
        // compose across that boundary without rerunning the gate or an action.
        let mayChoose = system.own?.chooses == true ? "true"
            : system.members.map { "\($0.typeName)._inputCanChoose" }.joined(separator: " || ")
        let counts = ownedSaidSource(system, host: host, own: compiled, unbounded: unbounded)
        // Without an `@Outputs` enum, `_Said` has no value, and the body of a function taking one is empty.
        let says = saysOwnOutputs(system)
        let namesOutput = host.memberBlock.members.contains { $0.decl.as(EnumDeclSyntax.self)?.name.text == "Output" }
        let said = says ? """
            @_documentation(visibility: internal)
            public var _said: [_Said] {
                get { _swiftTLAOutputs._said }
                set { _swiftTLAOutputs._said = newValue }
            }
            """ : """
            @_documentation(visibility: internal)
            public var _said: [_Said] {
                get { [] }
                // A model that declares no outputs says nothing.
                set {}
            }
            """
        // What it says goes to its holder, as the composer reads it (`_LinkedComposable`).
        let outputs = says ? """
            @_documentation(visibility: internal)
            public static func _ownedObservation(_ _output: _Said) -> SwiftTLA.TransitionEffectObservation? {
                _Outputs._observation(_output)
            }
            @_documentation(visibility: internal)
            public static func _linkedOutput(_ _said: _Said) -> _Said? { _said }
            @_documentation(visibility: internal)
            public static func _linkedOutputFormal(_ _output: _Said) -> SwiftTLA.TLAValue {
                SwiftTLA._LinkedFormal.message(_Outputs._observation(_output))
            }
            """ : """
            @_documentation(visibility: internal)
            public static func _linkedOutput(_ _said: _Said) -> SwiftTLA._NoOutput? {}
            @_documentation(visibility: internal)
            public static func _linkedOutputFormal(_ _output: SwiftTLA._NoOutput) -> SwiftTLA.TLAValue {}
            """
        let storage = system.members.map { "SwiftTLA._holdsOwnedTurnState(\($0.typeName).self)" }
        let take = cases.take.isEmpty ? "return false" : """
            do {
                switch _turn.box {
                \((cases.take + ["default: return false"]).joined(separator: "\n"))
                }
            } catch is SwiftTLA.Refusal {
                return false
            }
            """
        return """
            \(fairness)
            \(claims.joined(separator: "\n"))
            @_documentation(visibility: internal)
            public typealias _Input = Machine.Action
            @_documentation(visibility: internal)
            public static var _inputCanChoose: SwiftTLA.TLAValue.BooleanLiteralType { \(mayChoose) }
            @_documentation(visibility: internal)
            public static let _holdsTurnState: SwiftTLA.TLAValue.BooleanLiteralType =
                \(storage.joined(separator: " && "))
            @_documentation(visibility: internal)
            public typealias _Turn = SwiftTLA._OwnedTurn
            \(ownedActionSource(system, compiled: compiled, hasTurnBindings: hasTurnBindings))
            @_documentation(visibility: internal)
            public typealias _Said = \(systemSpecificationName).Output
            \(says && !namesOutput ? "public typealias Output = _Said" : "")
            @_documentation(visibility: internal)
            public static var _strong: SwiftTLA.TLAValue.BooleanLiteralType { false }
            @_documentation(visibility: internal)
            public static func _sends(_ _turn: _Turn) -> SwiftTLA.LinkSlots {
                switch _turn.box {
                \((counts.turns + ["default: \(unbounded)"]).joined(separator: "\n"))
                }
            }
            @_documentation(visibility: internal)
            public static func _sends(_ _input: _Input) -> SwiftTLA.LinkSlots {
                \(counts.inputs.joined(separator: "\n"))
                return \(unbounded)
            }
            @_documentation(visibility: internal)
            public static func _mostSaid(byAction _name: SwiftTLA.TLAValue.StringLiteralType) -> SwiftTLA.TLAValue.IntegerLiteralType? {
                switch _name {
                \((counts.actions + ["default: nil"]).joined(separator: "\n"))
                }
            }
            @_documentation(visibility: internal)
            public static func _port(_ _said: _Said) -> SwiftTLA.TLAValue.IntegerLiteralType { \(says ? "0" : "") }
            \(said)
            \(ownedTurnsSource(system, hasTurnBindings: hasTurnBindings))
            @_documentation(visibility: internal)
            public static func _holdsActions(_ _turn: _Turn) -> SwiftTLA.TLAValue.BooleanLiteralType {
                _turn.box >= \(system.own == nil ? 0 : 1)
            }
            @_documentation(visibility: internal)
            public mutating func _take(_ _turn: _Turn) -> SwiftTLA.TLAValue.BooleanLiteralType {
                SwiftTLA._stepInPlace { try _take(_turn, includeStutters: false) } == true
            }
            public mutating func _take(_ _turn: _Turn, includeStutters _includeStutters: \(nativeBoolType)) throws -> \(nativeBoolType) {
                \(take)
            }
            @_documentation(visibility: internal)
            public mutating func _apply(_ _input: _Input) -> SwiftTLA.TLAValue.BooleanLiteralType {
                _apply(_input, admitted: false)
            }
            @_documentation(visibility: internal)
            public mutating func _apply(_ _input: _Input, admitted _admitted: \(nativeBoolType)) -> \(nativeBoolType) {
                \(cases.apply)
            }
            @_documentation(visibility: internal)
            public var _linkedKey: SwiftTLA._LinkedKey {
                SwiftTLA._LinkedKey(structuralIdentity)
            }
            @_documentation(visibility: internal)
            public var _linkedFormal: SwiftTLA.TLAValue {
                \(ownedFormal(system))
            }
            // Its inputs' key, formal value and name are the runtime's (`_LinkedComposable`'s extensions).
            @_documentation(visibility: internal)
            public static func _linkedName(_ _turn: _Turn) -> SwiftTLA.TLAValue.StringLiteralType {
                \(ownTurnNames(compiled))\(memberTurnNames(system))
            }
            // Its members are owned: they live inside it, and it declares no link. The composer reads each one's state
            // through it, so each must be one it can read.
            @_documentation(visibility: internal)
            public func _compose(_ _wiring: inout SwiftTLA._LinkWiring<Self>) {
                \(system.members.map(ownedWiring).joined(separator: "\n"))
            }
            @_documentation(visibility: internal)
            public static func _linkedInput(_ _action: Machine.Action) -> _Input { _action }
            \(holderInputs(system))
            \(outputs)
            """
    }
}

extension SwiftBackend {
    /// The one model protocol (`_LinkedModel`) and the composer's view of it (`_LinkedComposable`) on the author's
    /// struct of a model that holds only `@Linked` members (`WiredSystemSyntax.System.holdsOnlyLinked`). Its inputs are
    /// the system's own actions and, for each member, what the member's outbox carries to its `@Outputs(of:)` method.
    /// Each step is the author's method called on the struct (`_LinkedHolding.step`): what it sends through `$m` is
    /// what it says on the link `m`, and what it says through `outputs` stays in its outbox. `_sends` is the most each
    /// step can say on each link (`LinkedSendCount`).
    /// The own actions that answer a caller who awaits them: each one's case of the model's `Machine.Action`, and its
    /// answer, the author's method called on the struct `model` in place.
    static func ownAnswers(_ system: WiredSystemSyntax.System, host: StructDeclSyntax)
        -> [(pattern: String, reply: (_ model: String) -> String)] {
        guard let own = system.own else { return [] }
        func name(_ identifier: String) -> String { "`" + identifier + "`" }
        let answering = Set(host.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .filter { $0.signature.returnClause != nil }.map(\.name.text))
        return zip(own.actions, own.actionLabels).compactMap { action, labels in
            guard answering.contains(action) else { return nil }
            let values = labels.indices.map { "_\($0)" }
            let pattern = values.isEmpty ? "" : "(" + values.map { "let " + $0 }.joined(separator: ", ") + ")"
            let arguments = zip(labels, values).map { label, value in label.map { "\($0): \(value)" } ?? value }
            return (".\(name(WiredSystemSyntax.inputCaseName(action)))(.\(name(action))\(pattern))", { model in
                "SwiftTLA._linkedResult(\(model).\(name(action))(\(arguments.joined(separator: ", "))), "
                    + "operation: Self.\(name("_LinkedOperation_" + action)))"
            })
        }
    }

    /// The compiler's own count of what each step of `system` sends on each link, from its send sites
    /// (`LinkedSendCount`), as a `_swiftTLAMostSends` table: the stand-in for a model no gate read, which only the test
    /// targets' `KnownGateGaps` lists name. Each such model moves to a target the gate plugin reads, and then this goes.
    package static func standInMostSends(_ system: WiredSystemSyntax.System, host: StructDeclSyntax) -> String {
        let links = system.members.filter(\.isLinked) + system.requirements
        let owned = system.members.filter { !$0.isLinked }
        let methods = Dictionary(host.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .map { ($0.name.text, $0) }, uniquingKeysWith: { first, _ in first })
        let count = LinkedSendCount(links: links.map(\.handle), owned: Dictionary(uniqueKeysWithValues: owned.map { member in
            (member.handle, (type: member.typeName, handler: system.handlers.first { $0.memberHandle == member.handle }
                .flatMap { methods[$0.method] }))
        }), given: Dictionary(uniqueKeysWithValues: owned.map { member in
            (member.handle, member.bindings.map { (label: $0.label, target: $0.target) })
        }), in: host)
        func row(_ step: String, _ function: FunctionDeclSyntax) -> String {
            let most = count.most(in: function)
            // What an owned member sends on a link the model gives it is in the member's link table, which only a
            // holder of links has; it can't be named here, so the model stops at its first step instead.
            let cells = links.enumerated().map { link in
                let cell = most[link.offset + 1]
                let known = !cell.description.contains("._linkMost(") && !cell.description.contains("._linkPort(")
                return "\(String(reflecting: link.element.handle)): "
                    + (known ? cell.description : "SwiftTLA._noStandInCount(\(String(reflecting: step)))")
            }
            return "\(String(reflecting: step)): [" + (cells.isEmpty ? ":" : cells.joined(separator: ", ")) + "]"
        }
        var rows: [String] = []
        for action in system.own?.actions ?? [] {
            if let function = LinkedSendCount.action(named: action, in: host) { rows.append(row(action, function)) }
        }
        for step in system.own?.memberSteps ?? [] {
            if let method = LinkedSendCount.action(named: step, in: host) { rows.append(row(step, method)) }
        }
        for member in links {
            if let handler = system.handlers.first(where: { $0.memberHandle == member.handle }) {
                rows.append(row("$" + member.handle + ".outputs", handler.declaration))
            }
        }
        return "[" + (rows.isEmpty ? ":" : rows.joined(separator: ", ")) + "]"
    }

    static func linkedHolderSource(_ system: WiredSystemSyntax.System, host: StructDeclSyntax, own compiled: MacroCompilation?)
        -> String {
        guard system.holdsOnlyLinked, let own = system.own else { return "" }
        func name(_ identifier: String) -> String { "`" + identifier + "`" }
        // The links it holds, then the links its holder gives it (`requirements`), each a port in this order. Its owned
        // members live inside it: their turns are its turns, and their outputs go to its methods inside the same step.
        let links = system.members.filter(\.isLinked) + system.requirements
        let owned = system.members.filter { !$0.isLinked }
        let says = saysOwnOutputs(system)
        let methodsByName = Dictionary(host.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .map { ($0.name.text, $0) }, uniquingKeysWith: { first, _ in first })
        let count = LinkedSendCount(links: links.map(\.handle), owned: Dictionary(uniqueKeysWithValues: owned.map { member in
            (member.handle, (type: member.typeName, handler: system.handlers.first { $0.memberHandle == member.handle }
                .flatMap { methodsByName[$0.method] }))
        }), given: Dictionary(uniqueKeysWithValues: owned.map { member in
            (member.handle, member.bindings.map { (label: $0.label, target: $0.target) })
        }), in: host)
        func slots(_ counts: [LinkedSendCount.Count]) -> String {
            "SwiftTLA.LinkSlots([\(counts.map(\.description).joined(separator: ", "))])"
        }
        let methods = methodsByName
        let nothing = slots(Array(repeating: .known(0), count: links.count + 1))
        // The turns of its process that await an answer on a link: the call site is the turn's number in the plan.
        let plan = own.hasProcess ? own.gateCheck.model?.processes.first?.plan : nil
        let awaits = (plan?.turns ?? []).enumerated().compactMap { turn in turn.element.call.map { (site: turn.offset, role: $0.role) } }
        var inputCases: [String] = []
        // The author names the `@Outputs` enum; `_Outputs.Output` is it, whatever its name.
        var saidCases = says ? ["case _output(_Outputs.Output)"] : []
        var applies: [String] = []
        var sends: [String] = []
        var takes: [String] = []
        var formals: [String] = []
        var names: [String] = []
        var wiring: [String] = []
        // What a step says on each link is the gate's count (`_swiftTLAMostSends`), by the gate's name of the step; what
        // it says itself, port 0, is counted here.
        func gateSlots(_ action: String, said: LinkedSendCount.Count) -> String {
            slots([said] + links.map { link in
                .expression("SwiftTLA._gateMostSends(Self._swiftTLAMostSends, \(String(reflecting: action)), "
                    + "on: \(String(reflecting: link.handle)))")
            })
        }
        for action in own.actions {
            let input = name(WiredSystemSyntax.inputCaseName(action))
            applies.append("case .\(input)(let _own): _sent = SwiftTLA._LinkedHolding.step(&self) { "
                + "try _SwiftTLASystem.perform(_own, on: &$0) }")
            if let method = LinkedSendCount.action(named: action, in: host) {
                sends.append("if case ._action(.\(input)) = _input { return \(gateSlots(action, said: count.most(in: method)[0])) }")
            }
        }
        for member in links {
            let role = name(member.handle), type = member.typeName
            // A dictionary of copies: each send names its copy, and a removal is said in its place among the sends.
            if member.isCopies, let handler = system.handlers.first(where: { $0.memberHandle == member.handle }) {
                let id = "SwiftTLA.MemberID<\(type)>"
                let removal = name("_remove_" + member.handle)
                saidCases.append("case \(role)(\(id), \(type).Machine.Action)")
                saidCases.append("case \(removal)(\(id))")
                takes.append("case \(String(reflecting: member.handle)): _swiftTLALinkSaid.append(_message.removes "
                    + "? .\(removal)(_message.copy(as: \(id).self)) "
                    + ": .\(role)(_message.copy(as: \(id).self), _message.action(as: \(type).Machine.Action.self)))")
                inputCases.append("case \(role)(\(id), \(type)._Outputs.Output)")
                let labels = handler.declaration.signature.parameterClause.parameters.map(\.firstName.text)
                func argument(_ index: Int, _ value: String) -> String {
                    index < labels.count && labels[index] != "_" ? "\(labels[index]): \(value)" : value
                }
                applies.append("case .\(role)(let _id, let _output): _sent = SwiftTLA._LinkedHolding.step(&self) { "
                    + "try SwiftTLA._authoredStep($0.\(name(handler.method))(\(argument(0, "_output")), \(argument(1, "_id")))) }")
                sends.append("if case .\(role) = _input { return "
                    + "\(gateSlots("$" + member.handle + ".outputs", said: count.most(in: handler.declaration)[0])) }")
                formals.append("case .\(role)(_, let _output): SwiftTLA._LinkedFormal.delivery(_output, from: \(type).self)")
                names.append("case .\(role): \(String(reflecting: handler.method))")
                let given = member.bindings.map { "\(String(reflecting: $0.label)): \(String(reflecting: $0.target))" }
                // Its send and removal are every case it says when it says nothing else.
                let others = says || links.count > 1 ? "\ndefault: nil" : ""
                wiring.append("""
                    _wiring.copies(role: \(String(reflecting: member.handle)), capacity: \(member.capacity),
                                   handler: \(String(reflecting: handler.method)),
                                   given: [\(given.isEmpty ? ":" : given.joined(separator: ", "))],
                                   held: { $0._\(member.handle)._held },
                                   delivers: { _Input.\(role)($0, $1) },
                                   carries: { _said in
                                       switch _said {
                                       case .\(role)(let _id, let _action): .send(_id, _action)
                                       case .\(removal)(let _id): .remove(_id)\(others)
                                       }
                                   })
                    """)
                continue
            }
            saidCases.append("case \(role)(\(type).Machine.Action)")
            var carries = "carries: { if case .\(role)(let _action) = $0 { _action } else { nil } }"
            if awaits.contains(where: { $0.role == member.handle }) {
                // What its process awaits on the link carries where the answer goes back to.
                let asked = name("_ask_" + member.handle)
                saidCases.append("case \(asked)(\(type).Machine.Action, SwiftTLA.LinkedReturnAddress)")
                takes.append("""
                    case \(String(reflecting: member.handle)):
                        let _action = _message.action(as: \(type).Machine.Action.self)
                        _swiftTLALinkSaid.append(_message.address.map { .\(asked)(_action, $0) } ?? .\(role)(_action))
                    """)
                carries += ", asks: { if case .\(asked)(let _action, let _address) = $0 { (_action, _address) } else { nil } }"
            } else if member.requiresLink {
                // A link its holder gives it: inside a step of a holder that owns it, the send is the holder's.
                takes.append("case \(String(reflecting: member.handle)): "
                    + "if !SwiftTLA._LinkedHolding.forward(_message) { "
                    + "_swiftTLALinkSaid.append(.\(role)(_message.action(as: \(type).Machine.Action.self))) }")
            } else {
                takes.append("case \(String(reflecting: member.handle)): "
                    + "_swiftTLALinkSaid.append(.\(role)(_message.action(as: \(type).Machine.Action.self)))")
            }
            // A link its holder gives it: what it sends goes to that member, whose outputs go to their own holder.
            guard !member.requiresLink else {
                wiring.append("_wiring.given(role: \(String(reflecting: member.handle)), to: \(type).self, \(carries))")
                continue
            }
            guard let handler = system.handlers.first(where: { $0.memberHandle == member.handle }) else { continue }
            inputCases.append("case \(role)(\(type)._Outputs.Output)")
            let given = member.bindings.map { "\(String(reflecting: $0.label)): \(String(reflecting: $0.target))" }
            let label = handler.declaration.signature.parameterClause.parameters.first?.firstName.text
            let argument = label == nil || label == "_" ? "_output" : "\(label!): _output"
            applies.append("case .\(role)(let _output): _sent = SwiftTLA._LinkedHolding.step(&self) { "
                + "try SwiftTLA._authoredStep($0.\(name(handler.method))(\(argument))) }")
            sends.append("if case .\(role) = _input { return "
                + "\(gateSlots("$" + member.handle + ".outputs", said: count.most(in: handler.declaration)[0])) }")
            formals.append("case .\(role)(let _output): SwiftTLA._LinkedFormal.delivery(_output, from: \(type).self)")
            names.append("case .\(role): \(String(reflecting: handler.method))")
            wiring.append("""
                _wiring.link(_\(member.handle)._start, role: \(String(reflecting: member.handle)), capacity: \(member.capacity),
                             handler: \(String(reflecting: handler.method)), given: [\(given.isEmpty ? ":" : given.joined(separator: ", "))],
                             delivers: { _Input.\(role)($0) }, \(carries))
                """)
        }
        // Its process's turns, numbered as its own machine numbers them, each the author's `@Step` method.
        let turnMethods = (compiled?.insideTurnActions ?? []).map { compiled?.methods[$0.compiledAction]?.name }
        let hasTurns = own.hasProcess && !turnMethods.isEmpty
        let mostAnyTurn = turnMethods.compactMap { $0.flatMap { methods[$0] } }.map(count.most(in:))
            .reduce(into: Array(repeating: .known(0), count: links.count + 1)) { $0 = LinkedSendCount.larger($0, $1) }
        // A turn the compiler writes from the process body, such as the region before an await, has no method of the
        // author's: it sends nothing when the gate finds no send in it, and may send as much as any turn otherwise.
        let formal = own.gateCheck.model
        let steps = (formal?.processes.first?.steps ?? []).compactMap { formal?.actions[$0] }
        let quiet = Array(repeating: LinkedSendCount.Count.known(0), count: links.count + 1)
        let turnSends = turnMethods.enumerated().map { turn in
            let sendsNothing = steps.indices.contains(turn.offset) && Stmt.mostMessages(in: steps[turn.offset].body).isEmpty
            var most = turn.element.flatMap { methods[$0] }.map(count.most(in:)) ?? (sendsNothing ? quiet : mostAnyTurn)
            // A turn that awaits an answer sends its request on the link.
            if let call = plan?.turns.indices.contains(turn.offset) == true ? plan?.turns[turn.offset].call : nil,
               let port = links.firstIndex(where: { $0.handle == call.role }) {
                most[port + 1] += .known(1)
            }
            return "case \(turn.offset + 1): \(slots(most))"
        }
        // Each turn's name, as the export writes it: its `@Step` method's (as `ownTurnNames` names a holder's of owned members).
        let turnNames = turnMethods.indices.map { index -> String in
            let step = plan?.turns.indices.contains(index) == true ? plan?.turns[index] : nil
            let name = step.map { $0.method.tla ?? $0.name } ?? turnMethods[index] ?? "\(index + 1)"
            return "case \(index + 1): \(String(reflecting: name))"
        }
        // With owned members, a turn is the own process's or an owned member's (`ownedTurnMembers`).
        let ownedTurns = owned.isEmpty ? nil : ownedTurnMembers(owned, system: system, hasTurns: hasTurns, count: count,
                                                                  nothing: nothing, slots: slots, turnSends: turnSends,
                                                                  turnNames: turnNames)
        // An own action a caller awaits answers on the struct, in place, inside one step of the holder.
        let answers = ownAnswers(system, host: host).map { answer in
            "case \(answer.pattern):\n_sent = SwiftTLA._LinkedHolding.step(&self) {\n_reply = try \(answer.reply("$0"))\n}"
        }
        if !awaits.isEmpty {
            // The answer its process waits for moves the process on, on its own machine loaded from the struct.
            inputCases.append("case _answer(SwiftTLA.TransitionEffectObservation, SwiftTLA.LinkedReturnAddress)")
            applies.append("""
                case ._answer(let _reply, let _address):
                    guard \(owned.isEmpty ? "let" : "var") _next = try? OwnMachine._heldMachine(self)
                        ._systemReceiving(_reply, address: _address)._systemModel()
                    else { return false }
                    \(owned.map { "_next.\(name($0.handle)) = \(name($0.handle))\n" }.joined())self = _next
                    _sent = []
                """)
            formals.append("case ._answer(let _reply, _): (try? _reply.formalValue) ?? SwiftTLA.TLAValue.tuple([])")
            names.append("case ._answer(let _reply, _): \"_answer_\\(_reply)\"")
        }
        // An owned member sends on a link the model gives it under its own name for the link.
        var aliases: [String: [String]] = [:]
        for member in owned {
            for link in member.bindings where link.label != link.target && aliases[link.target]?.contains(link.label) != true {
                aliases[link.target, default: []].append(link.label)
            }
        }
        takes = takes.map { take in
            for (target, labels) in aliases where take.hasPrefix("case \(String(reflecting: target)):") {
                let names = ([target] + labels).map { String(reflecting: $0) }.joined(separator: ", ")
                return "case \(names):" + take.dropFirst("case \(String(reflecting: target)):".count)
            }
            return take
        }
        // A message on none of its links is an owned member's, on one of the member's own links, sent by a method of the
        // member the step called: it is the member's send, which the composer takes through its door.
        let ownedLinkSend = owned.isEmpty ? "default: preconditionFailure(\"A model sends only on its own links.\")" : """
            default:
                guard SwiftTLA._LinkedHolding.forward(_message) else {
                    preconditionFailure("A model sends only on its own links and its owned members'.")
                }
            """
        let record = """
            for _message in _sent {
                switch _message.role {
                \((takes + [ownedLinkSend]).joined(separator: "\n"))
                }
            }
            """
        let turnMembers = ownedTurns ?? (hasTurns ? """
            @_documentation(visibility: internal)
            public typealias _Turn = SwiftTLA.TLAValue.IntegerLiteralType
            @_documentation(visibility: internal)
            public func _turns<_E: Error>(_ _visit: (_Turn) throws(_E) -> Void) throws(_E) {
                for _turn in OwnMachine._heldTurns { try _visit(_turn) }
            }
            @_documentation(visibility: internal)
            public static func _sends(_ _turn: _Turn) -> SwiftTLA.LinkSlots {
                switch _turn {
                \((turnSends + ["default: \(nothing)"]).joined(separator: "\n"))
                }
            }
            @_documentation(visibility: internal)
            public mutating func _take(_ _turn: _Turn) -> SwiftTLA.TLAValue.BooleanLiteralType {
                let _sent = SwiftTLA._LinkedHolding.step(&self) {
                    guard try OwnMachine._heldTake(_turn, on: &$0) else { throw SwiftTLA._LinkedHolding.Declined() }
                }
                guard let _sent else { return false }
                \(record)
                return true
            }
            @_documentation(visibility: internal)
            public static func _linkedName(_ _turn: _Turn) -> SwiftTLA.TLAValue.StringLiteralType {
                switch _turn {
                \((turnNames + ["default: \"\\(_turn)\""]).joined(separator: "\n"))
                }
            }
            """ : """
            @_documentation(visibility: internal)
            public typealias _Turn = Never
            @_documentation(visibility: internal)
            public func _turns<_E: Error>(_ _visit: (_Turn) throws(_E) -> Void) throws(_E) {}
            @_documentation(visibility: internal)
            public static func _sends(_ _turn: _Turn) -> SwiftTLA.LinkSlots {}
            @_documentation(visibility: internal)
            public mutating func _take(_ _turn: _Turn) -> SwiftTLA.TLAValue.BooleanLiteralType {}
            @_documentation(visibility: internal)
            public static func _linkedName(_ _turn: _Turn) -> SwiftTLA.TLAValue.StringLiteralType {}
            """)
        let ports = (says ? ["case ._output: 0"] : []) + links.enumerated().map { link in
            let asked = awaits.contains { $0.role == link.element.handle } ? ", .\(name("_ask_" + link.element.handle))" : ""
            let removes = link.element.isCopies ? ", .\(name("_remove_" + link.element.handle))" : ""
            return "case .\(name(link.element.handle))\(asked)\(removes): \(link.offset + 1)"
        }
        let said = says ? """
            public var _said: [_Said] {
                get { _swiftTLAOutputs._said.map(_Said._output) + _swiftTLALinkSaid }
                set {
                    _swiftTLAOutputs._said = newValue.compactMap { if case ._output(let _output) = $0 { _output } else { nil } }
                    _swiftTLALinkSaid = newValue.filter { if case ._output = $0 { false } else { true } }
                }
            }
            """ : """
            public var _said: [_Said] {
                get { _swiftTLALinkSaid }
                set { _swiftTLALinkSaid = newValue }
            }
            """
        let outputs = says ? """
            public static func _linkedOutput(_ _said: _Said) -> _Outputs.Output? {
                if case ._output(let _output) = _said { _output } else { nil }
            }
            public static func _linkedOutputFormal(_ _output: _Outputs.Output) -> SwiftTLA.TLAValue {
                SwiftTLA._LinkedFormal.message(_Outputs._observation(_output))
            }
            """ : """
            public static func _linkedOutput(_ _said: _Said) -> SwiftTLA._NoOutput? { nil }
            public static func _linkedOutputFormal(_ _output: SwiftTLA._NoOutput) -> SwiftTLA.TLAValue {}
            """
        let ownChecked = own.gateCheck
        let claims = authorAnswers(of: host, positions: [])
        // Its own marks, read from its struct without its members: its whole next step, its process, its actions. Its
        // members write their own, and the composer promises each mailbox's delivery. Its turns are its process's steps
        // in `turnMethods` order; a holder whose turn the gate can't name writes none, so its claims stay undecided.
        let fairness = ownChecked.model.map { model -> [String] in
            guard !owned.contains(where: \.isCopies) else { return [] }
            let actions = Dictionary(model.actions.enumerated().map { ($0.element.name.unescapedSwift, $0.offset) },
                                     uniquingKeysWith: { first, _ in first })
            let turns = turnMethods.map { $0.flatMap { actions[$0] } }
            guard hasTurns ? turns.allSatisfy({ $0 != nil }) : !own.hasProcess else { return [] }
            let inputs = Dictionary(uniqueKeysWithValues: own.actions.map { action in
                (action, "._action(.\(name(WiredSystemSyntax.inputCaseName(action))))")
            })
            let processes = hasTurns ? ownChecked.processes : []
            let numbers = turns.compactMap { $0 }
            guard !owned.isEmpty else { return linkedFairness(of: model, processes: processes, turns: numbers, inputs: inputs) }
            // Only the holder's process takes ._own turns. Each owned role wraps its own member's process turns.
            guard let marks = fairnessConditions(of: model, processes: processes, turns: numbers, inputs: inputs, turnIs: {
                "if case ._own(let _number) = _turn { [\($0)].contains(_number) } else { false }"
            }) else { return [] }
            let members = owned.map { member in
                """
                SwiftTLA._LinkedFairness<Self>.mixed(\(member.typeName).self, named: \(String(reflecting: member.handle))) {
                    if case .\(name(member.handle))(let _inner) = $0 { _inner } else { nil }
                }
                """
            }
            return ["""
                public static var _linkedFairness: [SwiftTLA._LinkedFairness<Self>]? {
                    SwiftTLA._LinkedFairness.all([[\(marks.joined(separator: ",\n"))], \(members.joined(separator: ",\n"))])
                }
                """]
        } ?? []
        return """
            \(claims.joined(separator: "\n"))
            \(fairness.joined(separator: "\n"))
            @_documentation(visibility: internal)
            public enum _Input: Sendable {
                case _action(Machine.Action)
                \(inputCases.joined(separator: "\n"))
            }
            \(inputCases.isEmpty || owned.isEmpty ? "" : """
            @_documentation(visibility: internal)
            public static func _isRequest(_ _input: _Input) -> SwiftTLA.TLAValue.BooleanLiteralType {
                if case ._action = _input { return true }
                return false
            }
            """)
            @_documentation(visibility: internal)
            public enum _Said: Sendable {
                \(saidCases.joined(separator: "\n"))
            }
            \(turnMembers)
            private var _swiftTLALinkSaid: [_Said] = []
            private mutating func _swiftTLARecordSent(_ _sent: [SwiftTLA._LinkedHolding.Sent]) {
                \(record)
            }
            @_documentation(visibility: internal)
            \(said)
            @_documentation(visibility: internal)
            public static var _strong: SwiftTLA.TLAValue.BooleanLiteralType { false }
            @_documentation(visibility: internal)
            public static func _sends(_ _input: _Input) -> SwiftTLA.LinkSlots {
                \(sends.joined(separator: "\n"))
                return \(nothing)
            }
            @_documentation(visibility: internal)
            public static func _port(_ _said: _Said) -> SwiftTLA.TLAValue.IntegerLiteralType {
                switch _said {
                \(ports.joined(separator: "\n"))
                }
            }
            @_documentation(visibility: internal)
            public mutating func _apply(_ _input: _Input) -> SwiftTLA.TLAValue.BooleanLiteralType {
                let _sent: [SwiftTLA._LinkedHolding.Sent]?
                switch _input {
                case ._action(let _action):
                    switch _action {
                    \((applies.prefix(own.actions.count) + ["default: return false"]).joined(separator: "\n"))
                    }
                \(applies.dropFirst(own.actions.count).joined(separator: "\n"))
                }
                guard let _sent else { return false }
                \(record)
                return true
            }
            @_documentation(visibility: internal)
            public var _linkedKey: SwiftTLA._LinkedKey { SwiftTLA._LinkedKey(SwiftTLA._HeldKey<Self>(self)) }
            @_documentation(visibility: internal)
            public var _linkedFormal: SwiftTLA.TLAValue {
                \(owned.isEmpty ? "SwiftTLA._LinkedFormal.record(try? SwiftTLA._heldFormal(OwnMachine.self, self))" : ownedFormal(system))
            }
            @_documentation(visibility: internal)
            // A member's output need not be Hashable: a message is told apart by how the export writes it.
            public static func _linkedKey(_ _input: _Input) -> SwiftTLA._LinkedKey { SwiftTLA._LinkedKey(_linkedFormal(_input)) }
            @_documentation(visibility: internal)
            public static func _linkedFormal(_ _input: _Input) -> SwiftTLA.TLAValue {
                switch _input {
                case ._action(let _action):
                    SwiftTLA._LinkedFormal.message(try? Machine._systemFormalCall(for: _action),
                                                   labels: Machine._systemFormalLabels(for: _action))
                \(formals.joined(separator: "\n"))
                }
            }
            @_documentation(visibility: internal)
            public static func _linkedName(_ _input: _Input) -> SwiftTLA.TLAValue.StringLiteralType {
                switch _input {
                case ._action(let _action): (try? Machine._systemFormalCall(for: _action).name) ?? "\\(_action)"
                \(names.joined(separator: "\n"))
                }
            }
            @_documentation(visibility: internal)
            public func _compose(_ _wiring: inout SwiftTLA._LinkWiring<Self>) {
                \((owned.map(ownedWiring) + wiring).joined(separator: "\n"))
            }
            @_documentation(visibility: internal)
            public static func _linkedInput(_ _action: Machine.Action) -> _Input { ._action(_action) }
            \(holderInputs(system))
            /// The port of the link `role`, as `_port` numbers what is said on it.
            @_documentation(visibility: internal)
            public static func _linkPort(_ _role: Swift.String) -> SwiftTLA.TLAValue.IntegerLiteralType {
                switch _role {
                \((links.enumerated().map { "case \(String(reflecting: $0.element.handle)): \($0.offset + 1)" }
                    + ["default: preconditionFailure(\"No link \\(_role).\")"]).joined(separator: "\n"))
                }
            }
            /// The most one of its actions sends on the link `role`.
            @_documentation(visibility: internal)
            public static func _linkMost(_ _role: Swift.String) -> SwiftTLA.TLAValue.IntegerLiteralType {
                switch _role {
                \((links.enumerated().map { link in
                    let counts = own.actions.compactMap { methods[$0] }.map { count.most(in: $0)[link.offset + 1].description }
                    // A model without actions of its own sends nothing on the link itself.
                    let most = counts.isEmpty ? "0" : "Swift.max(0, \(counts.joined(separator: ", ")))"
                    return "case \(String(reflecting: link.element.handle)): \(most)"
                } + ["default: 0"]).joined(separator: "\n"))
                }
            }
            \(answers.isEmpty ? "" : """
            @_documentation(visibility: internal)
            public mutating func _answer(_ _input: _Input) -> SwiftTLA.TransitionEffectObservation? {
                guard case ._action(let _action) = _input else { return nil }
                var _reply: SwiftTLA.TransitionEffectObservation?
                let _sent: [SwiftTLA._LinkedHolding.Sent]?
                switch _action {
                \((answers + ["default: return nil"]).joined(separator: "\n"))
                }
                guard let _sent, let _reply else { return nil }
                _swiftTLARecordSent(_sent)
                return _reply
            }
            """)
            \(awaits.isEmpty ? "" : """
            @_documentation(visibility: internal)
            public static func _linkedAnswered(_ _reply: SwiftTLA.TransitionEffectObservation, to _address: SwiftTLA.LinkedReturnAddress)
                -> _Input? { ._answer(_reply, _address) }
            @_documentation(visibility: internal)
            public static var _linkedAwaitSites: [Int] { \(awaits.map(\.site)) }
            """)
            \(outputs)
            """
    }

    /// The turns of a holder of linked members that also owns members: its own process's turns, then each owned
    /// member's, which the member takes in place on the struct. The access goes through the member's property, so the
    /// holder's `@Outputs(of:)` method takes what the member said inside the same turn. Like a model of only owned
    /// members, it takes an input only once none of its turns can run.
    static func ownedTurnMembers(
        _ owned: [WiredSystemSyntax.System.Member], system: WiredSystemSyntax.System, hasTurns: Bool, count: LinkedSendCount,
        nothing: String, slots: ([LinkedSendCount.Count]) -> String, turnSends: [String], turnNames: [String]
    ) -> String {
        func name(_ identifier: String) -> String { "`" + identifier + "`" }
        var cases = hasTurns ? ["case _own(SwiftTLA.TLAValue.IntegerLiteralType)"] : []
        var visits = hasTurns ? ["for _turn in OwnMachine._heldTurns { try _visit(._own(_turn)) }"] : []
        var takes = hasTurns ? ["""
            case ._own(let _turn):
                _sent = SwiftTLA._LinkedHolding.step(&self) {
                    guard try OwnMachine._heldTake(_turn, on: &$0) else { throw SwiftTLA._LinkedHolding.Declined() }
                }
            """] : []
        var sends = hasTurns ? ["""
            case ._own(let _turn):
                switch _turn {
                \((turnSends + ["default: \(nothing)"]).joined(separator: "\n"))
                }
            """] : []
        var names = hasTurns ? ["""
            case ._own(let _turn):
                switch _turn {
                \((turnNames + ["default: \"\\(_turn)\""]).joined(separator: "\n"))
                }
            """] : []
        for member in owned {
            let role = name(member.handle), type = member.typeName
            let handler = system.handlers.first { $0.memberHandle == member.handle }
            // The member may itself hold members, in another file the macro cannot read: it is reached only through
            // the one model protocol, which every model has.
            cases.append("case \(role)(SwiftTLA._MemberTurn)")
            visits.append("try SwiftTLA._memberTurns(self.\(role)) { (_turn) throws(_E) in try _visit(.\(role)(_turn)) }")
            takes.append("""
                case .\(role)(let _turn):
                    _sent = SwiftTLA._LinkedHolding.step(&self) {
                        guard try SwiftTLA._memberTake(_turn, on: &$0.\(role)) else { throw SwiftTLA._LinkedHolding.Declined() }
                    }
                """)
            // Each output of the member's turn goes to the holder's method, and what it sends on a link the holder gives
            // it goes on that link (`_LinkedHolding.forward`).
            let sent = "SwiftTLA._memberSends(_turn, of: \(type).self)"
            let each = handler == nil ? count.none : count.most(ofOutputOf: member.handle).map { $0.times("\(sent)[0]") }
            let given = count.given(to: member.handle) { "\(sent)[\(type)._linkPort(\(String(reflecting: $0)))]" }
            let total = zip(each, given).map(+)
            let most = total.allSatisfy { $0 == .known(0) } ? nothing : slots(total)
            sends.append("case .\(role)\(most.contains("_turn") ? "(let _turn)" : ""): \(most)")
            names.append("case .\(role)(let _turn): \"\(member.handle)_\" + SwiftTLA._memberTurnName(_turn, of: \(type).self)")
        }
        return """
            @_documentation(visibility: internal)
            public enum _Turn: Equatable, Sendable {
                \(cases.joined(separator: "\n"))
            }
            @_documentation(visibility: internal)
            public static func _holdsActions(_ _turn: _Turn) -> SwiftTLA.TLAValue.BooleanLiteralType {
                \(hasTurns ? "if case ._own = _turn { return false }\nreturn true" : "true")
            }
            @_documentation(visibility: internal)
            public func _turns<_E: Error>(_ _visit: (_Turn) throws(_E) -> Void) throws(_E) {
                \(visits.joined(separator: "\n"))
            }
            @_documentation(visibility: internal)
            public static func _sends(_ _turn: _Turn) -> SwiftTLA.LinkSlots {
                switch _turn {
                \(sends.joined(separator: "\n"))
                }
            }
            @_documentation(visibility: internal)
            public mutating func _take(_ _turn: _Turn) -> SwiftTLA.TLAValue.BooleanLiteralType {
                let _sent: [SwiftTLA._LinkedHolding.Sent]?
                switch _turn {
                \(takes.joined(separator: "\n"))
                }
                guard let _sent else { return false }
                _swiftTLARecordSent(_sent)
                return true
            }
            @_documentation(visibility: internal)
            public static func _linkedName(_ _turn: _Turn) -> SwiftTLA.TLAValue.StringLiteralType {
                switch _turn {
                \(names.joined(separator: "\n"))
                }
            }
            """
    }
}
