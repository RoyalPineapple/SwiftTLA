import SwiftSyntax
import SwiftTLAOutputGraph

extension OutputGraphReader {
    /// The client gate already resolved these roles. An open receiver has no
    /// output graph until Swift binds the specialization that owns it.
    static func declaration(_ graph: OwnedOutputGraph) -> String {
        declaration(body: expression(graph))
    }

    private static func expression(_ graph: OwnedOutputGraph) -> String {
        expression(model: graph.model, outputs: graph.outputs,
            actions: graph.actions.sorted { $0.key < $1.key }.map { ($0.key, $0.value) },
            handlers: graph.handlers, members: graph.members.mapValues { expression($0()) })
    }

    package static func declaration(
        model: String, outputs: [String], actions: [(name: String, reach: OwnedOutputGraph.Reach)],
        handlers: [OwnedOutputGraph.Handler], members: [String: String]
    ) -> String {
        declaration(body: expression(model: model, outputs: outputs, actions: actions, handlers: handlers, members: members))
    }

    private static func expression(
        model: String, outputs: [String], actions operations: [(name: String, reach: OwnedOutputGraph.Reach)],
        handlers consumers: [OwnedOutputGraph.Handler], members roles: [String: String]
    ) -> String {
        func text(_ names: [String]) -> String { names.map { String(reflecting: $0) }.joined(separator: ", ") }
        func source(_ reach: OwnedOutputGraph.Reach) -> String {
            let calls = reach.calls.map { ".init(member: \(String(reflecting: $0.member)), action: \(String(reflecting: $0.action)))" }
            return ".init(emits: [\(text(reach.emits))], calls: [\(calls.joined(separator: ", "))])"
        }
        let actions = operations.map { "\(String(reflecting: $0.name)): \(source($0.reach))" }
        let handlers = consumers.map { handler in
            let arms = handler.arms.map { arm in
                ".init(cases: \(arm.cases.map { "[\(text($0))]" } ?? "nil"), reach: \(source(arm.reach)), "
                    + "file: \(String(reflecting: arm.file)), line: \(arm.line))"
            }
            return ".init(member: \(String(reflecting: handler.member)), method: \(String(reflecting: handler.method)), "
                + "arms: [\(arms.joined(separator: ", "))])"
        }
        let members = roles.sorted { $0.key < $1.key }
            .map { "\(String(reflecting: $0.key)): { \($0.value) }" }
        return """
            SwiftTLA.OwnedOutputGraph(
                model: \(String(reflecting: model)),
                outputs: [\(text(outputs))],
                actions: [\(actions.isEmpty ? ":" : actions.joined(separator: ", "))],
                handlers: [\(handlers.joined(separator: ", "))],
                members: [\(members.isEmpty ? ":" : members.joined(separator: ", "))]
            )
            """
    }

    private static func declaration(body: String) -> String {
        """
        /// What the model's actions and output methods say and call: a model holding this one finds owned members whose
        /// outputs answer each other without end.
        static var _swiftTLAOutputGraph: SwiftTLA.OwnedOutputGraph {
            \(body)
        }
        """
    }
}

extension Gate.Result.Binding {
    /// Constrain the original nominal type. Extending an alias would move the
    /// receipt onto a different receiver when a client edits the alias alone.
    package func source(in target: String) -> String {
        let arguments = receivers.map(\.name) + payloads
        let constraints = zip(parameters, arguments).map { parameter, argument in
            "\(parameter) == \(argument)"
        }.joined(separator: ", ")
        var checks = [
            "Swift.ObjectIdentifier(Self.self) == Swift.ObjectIdentifier(\(alias.name).self)",
            "Self._swiftTLADeclaration?.digest == \(String(reflecting: template.digest))"
        ]
        for receiver in receivers {
            checks.append("\(receiver.name)._swiftTLAGateRecorded")
            checks.append("\(receiver.name)._swiftTLADeclaration?.digest == \(String(reflecting: receiver.digest))")
        }
        checks.append("SwiftTLAGateRecord()._record_\(target).contains(\(String(reflecting: alias.key)))")
        let needsAccess = !owner.stepResults.isEmpty || owner.authoredInputs?.isEmpty == false
        let predicate = checks.joined(separator: "\n            && ")
        return """
            \(needsAccess ? "@_spi(SwiftTLABinding) " : "")import \(module)
            extension \(module).\(template.name) where \(constraints) {
                \(OutputGraphReader.declaration(outputGraph))
                nonisolated static var _swiftTLAGateRecorded: Swift.Bool { _swiftTLABindingReceipt }
                nonisolated static var _swiftTLABindingReceipt: Swift.Bool {
                    \(predicate)
                }
            }
            """
    }
}

extension Gate {
    /// Both the model macro and the build plugin see the declaration as Swift tokens.
    /// Ignore formatting and comments. Keep token boundaries and the enclosing Swift names.
    package struct Record: Sendable {
        package let name: String
        package let digest: String
        package let key: String

        /// The target record lives in a separate source file and has no
        /// specialization parameters for an open generic declaration.
        let canNameMachine: Bool
        /// A separate-file conformance has the visibility of the concrete
        /// receiver, even when a nested step enum is declared public.
        package let witnessAccess: String

        package static func stepAccess(_ name: String) -> String { "_swiftTLAStep_" + name }

        package static func namesMachine(_ declaration: some SyntaxProtocol) -> Bool {
            let item = Syntax(declaration)
            guard item.is(StructDeclSyntax.self) || item.is(EnumDeclSyntax.self) else { return true }
            guard item.as(StructDeclSyntax.self)?.genericParameterClause == nil,
                  item.as(EnumDeclSyntax.self)?.genericParameterClause == nil else { return false }
            return item.asProtocol(WithModifiersSyntax.self)?.modifiers.contains {
                $0.name.text == "private" || $0.name.text == "fileprivate"
            } != true
        }

        /// The record's member that says the gate accepted `model`, a name with its enclosing types (`Outer.Inner`).
        package static func judgedName(module: String, model: String) -> String {
            "_judged_" + module + "_" + model.replacingOccurrences(of: ".", with: "_")
        }

        /// A missing operation selects a process turn. A missing link selects ordinary outputs.
        /// Encode the components separately so role paths and escaped names cannot alias.
        package func demandName(module: String, operation: String?, link: String?) -> String {
            "_demand_" + fieldKey([module, name, digest, operation, link])
        }

        package func settingName(module: String, member: String) -> String {
            "_settings_" + fieldKey([module, name, digest, member])
        }

        package func enabledName(module: String) -> String {
            "_enabled_" + fieldKey([module, name, digest])
        }

        fileprivate func fieldKey(_ parts: [String?]) -> String {
            func component(_ text: String?) -> String {
                guard let text else { return "n" }
                return "s" + text.utf8.map { String(Int($0), radix: 16) }.map {
                    $0.count == 1 ? "0" + $0 : $0
                }.joined()
            }
            return parts.map(component).joined(separator: "_")
        }

        package static func templateName(module: String, model: String) -> String {
            "_template_" + module + "_" + model.replacingOccurrences(of: ".", with: "_")
        }

        package init(_ model: some NamedDeclSyntax, file: String, enclosing: [String]) {
            name = (enclosing + [model.name.text]).joined(separator: ".")
            let ancestry = sequence(first: Syntax(model), next: \.parent)
            canNameMachine = ancestry.allSatisfy { Self.namesMachine($0) }
            witnessAccess = ancestry.reduce(into: "public ") { access, node in
                guard !access.isEmpty, node.is(StructDeclSyntax.self) || node.is(EnumDeclSyntax.self),
                      let declaration = node.asProtocol(WithModifiersSyntax.self) else { return }
                let levels = declaration.modifiers.map { $0.name.text }
                if levels.contains("package") {
                    access = "package "
                } else if !levels.contains("public") && !levels.contains("open") {
                    access = ""
                }
            }
            let filename = file.split(separator: "/").last ?? ""
            // A stable FNV-1a checksum for stale build products. Swift.Hasher changes between processes.
            var checksum: UInt64 = 0xcbf2_9ce4_8422_2325
            for token in model.tokens(viewMode: .sourceAccurate) {
                for byte in token.text.utf8 {
                    checksum = (checksum ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
                }
                checksum &*= 0x0000_0100_0000_01b3
            }
            digest = String(checksum, radix: 16)
            key = "\(filename):\(name):\(digest)"
        }
    }

    /// Models a target says no read can judge yet: each is named by hand in the target as
    /// `extension SwiftTLAGateRecord { static var _judged_<module>_<model>: Bool { true } }`, so it builds although the
    /// gate has not read it. The models of a file whose models are all named are left unread; the module-wide rules
    /// still read the file. Each name is a gap in the gate, and the list only shrinks.
    package struct KnownGaps: Sendable {
        package let models: [String]
        package let files: Set<String>
        package let problems: [String]

        package init(sources: [(file: String, source: String)], module: String) {
            var named: Set<String> = []
            var byFile: [String: [String]] = [:]
            for (file, source) in sources {
                let tree = Gate.parse(source)
                for item in tree.statements {
                    if let ext = item.item.as(ExtensionDeclSyntax.self), ext.extendedType.trimmedDescription == "SwiftTLAGateRecord" {
                        for member in ext.memberBlock.members {
                            guard let variable = member.decl.as(VariableDeclSyntax.self) else { continue }
                            for binding in variable.bindings {
                                guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else { continue }
                                let prefix = Record.judgedName(module: module, model: "")
                                if name.hasPrefix(prefix) { named.insert(String(name.dropFirst(prefix.count))) }
                            }
                        }
                    }
                }
                func collect(_ items: [DeclSyntax], enclosing: [String]) {
                    for decl in items {
                        guard let group = decl.asProtocol(DeclGroupSyntax.self), let named = decl.asProtocol(NamedDeclSyntax.self) else { continue }
                        let path = enclosing + [named.name.text]
                        if decl.is(StructDeclSyntax.self), group.attributes.contains(where: {
                            $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription.contains("TLAModel") == true
                        }) {
                            byFile[file, default: []].append(path.joined(separator: "_"))
                        }
                        collect(group.memberBlock.members.map(\.decl), enclosing: path)
                    }
                }
                collect(tree.statements.compactMap { $0.item.as(DeclSyntax.self) }, enclosing: [])
            }
            var files: Set<String> = []
            var problems: [String] = []
            for (file, models) in byFile where models.contains(where: named.contains) {
                if models.allSatisfy(named.contains) {
                    files.insert(file)
                } else {
                    let rest = models.filter { !named.contains($0) }.joined(separator: ", ")
                    problems.append("\(file): error: name every model of this file as a known gap, or none: \(rest) is not named")
                }
            }
            let declared = Set(byFile.values.joined())
            for model in named.sorted() where !declared.contains(model) {
                problems.append("error: the known gap \(model) is not a model of \(module)")
            }
            self.models = named.sorted()
            self.files = files
            self.problems = problems
        }
    }
}

extension Gate.Result {
    /// Each imported nominal holder has exactly one conformance per client.
    /// The client compiler supplies complete, checked members by receipt key.
    /// Missing entries leave the original binding receipt alone.
    package func machineBindings(_ render: (Binding) throws -> (members: String, fields: String, shared: String)) throws -> String {
        var declarations: [String] = []
        var shared: [String: (fields: String, members: String)] = [:]
        for binding in bindings.sorted(by: { $0.alias.key < $1.alias.key }) {
            guard binding.parameters.count == 1, binding.owner.model != nil else { continue }
            let argument: String, access: String
            if let receiver = binding.receivers.first, receiver.canNameMachine {
                argument = receiver.name
                access = receiver.witnessAccess
            } else if let value = binding.payloads.first {
                argument = value
                access = "public "
            } else { continue }
            let role = binding.receiverRole
            let emitted = try render(binding)
            if let prior = shared[role] {
                guard prior.fields == emitted.fields, prior.members == emitted.shared else {
                    throw Gate.HeaderError(message: "Bound receivers disagree on their common Swift value interface.",
                        source: binding.declaration.name)
                }
            } else {
                declarations.append(binding.selection(role: role, parameter: binding.parameters[0],
                                                      fields: emitted.fields, members: emitted.shared))
                shared[role] = (emitted.fields, emitted.shared)
            }
            declarations.append(binding.specialization(role: role, argument: argument, access: access, members: emitted.members))
        }
        return declarations.joined(separator: "\n")
    }
}

extension Gate.Result.Binding {
    /// Emit nominal machine declarations outside the constrained extensions.
    /// Swift cannot disambiguate two nested enums of the same name even when
    /// the extensions have disjoint same-type requirements.
    package var machineScope: String {
        "_SwiftTLABound_" + alias.fieldKey([module, template.name, alias.name, alias.digest])
    }

    package var receiverRole: String {
        "_SwiftTLAReceiver_" + template.fieldKey([module, template.name, template.digest])
    }

    fileprivate func selection(role: String, parameter: String, fields: String, members: String) -> String {
        let demands = Set(stored.joined().map { family in
            ["StepInput", "StepReply"].contains(family.role) ? family.role : "Output"
        })
        let constraints = ["HeldModel == Self"] + demands.sorted().map { "\($0): Swift.Hashable & SwiftTLA.TLAValueType" }
        let holder = module + "." + template.name
        let requirement = payloads.isEmpty
            ? "SwiftTLA.Model, SwiftTLA.SystemMemberModel, SwiftTLA._LinkedComposable, "
                + "SwiftTLA._HeldFields where " + constraints.joined(separator: ", ")
            : "Swift.Hashable, SwiftTLA.TLAValueType"
        // A plan's Model must already have a field witness. The field walk
        // depends only on the checked receiver's storage constraints. Making
        // that witness depend on the plan itself creates a recursive signature.
        // Payload leaves provide their walk in the defining module.
        let storage = fields.isEmpty ? "" : """
            @_documentation(visibility: internal)
            public protocol \(role)Storage: \(requirement) {}
            extension \(holder): SwiftTLA._HeldFields where \(parameter): \(role)Storage {
                \(fields)
            }
            """
        let receiver = fields.isEmpty ? requirement : role + "Storage"
        return """
            @_documentation(visibility: internal)
            public protocol \(role)Operations: SwiftTLA._OwnedSystemLoading {
                static func _inputs(_ model: Model, _ visit: (Action) throws -> Void) throws
                static func _apply(_ action: Action, on model: inout Model, admitted: Swift.Bool) -> Swift.Bool
                static func _turns<E: Swift.Error>(_ model: Model, _ visit: (SwiftTLA._OwnedTurn) throws(E) -> Void) throws(E)
                static func _ownedAction(_ turn: SwiftTLA._OwnedTurn) -> Action?
                static func _turnName(_ turn: SwiftTLA._OwnedTurn) -> Swift.String
                static func _finished(_ model: Model) -> Swift.Bool
                static func _take(_ turn: SwiftTLA._OwnedTurn, on model: inout Model, includeStutters: Swift.Bool) throws -> Swift.Bool
            }
            \(storage)
            @_documentation(visibility: internal)
            public protocol \(role): \(receiver) {
                associatedtype \(role)Plan: \(role)Operations where \(role)Plan.Model == \(holder)<Self>
                nonisolated static var \(role)Recorded: Swift.Bool { get }
            }
            extension \(holder): SwiftTLA.CheckableModel, SwiftTLA.SystemMemberModel,
                SwiftTLA._LinkedModel, SwiftTLA._LinkedComposable
                where \(parameter): \(role) {
                \(members)
                public typealias _SwiftTLASystem = \(parameter).\(role)Plan
                public typealias Configuration = _SwiftTLASystem.Configuration
                public typealias Interleaving = SwiftTLA.SystemMachine<_SwiftTLASystem>
                public typealias Machine = Interleaving
                public nonisolated static var _swiftTLAGateRecorded: Swift.Bool { \(parameter).\(role)Recorded }
            }
            """
    }

    fileprivate func specialization(role: String, argument: String, access: String, members: String) -> String {
        // A payload leaf's owned snapshot projects the authored value itself.
        let projection = payloads.isEmpty ? "" : """
            extension SwiftTLA.SystemMachine where Spec == \(machineScope)._SwiftTLASystem {
                public var state: Spec.Model {
                    do { return try _systemModel() }
                    catch { Swift.preconditionFailure("An owned snapshot must contain its checked root.") }
                }
            }
            """
        // Resolve the concrete, digest-checked overload in the receipt. An
        // unspecialized holder has neither this selection nor its machine.
        return """
            @_documentation(visibility: internal)
            \(access)enum \(machineScope) {
                \(members)
            }
            \(projection)
            extension \(argument): \(role) {
                \(access)typealias \(role)Plan = \(machineScope)._SwiftTLASystem
                \(access)nonisolated static var \(role)Recorded: Swift.Bool {
                    \(module).\(template.name)<\(argument)>._swiftTLABindingReceipt
                }
            }
            """
    }
}
