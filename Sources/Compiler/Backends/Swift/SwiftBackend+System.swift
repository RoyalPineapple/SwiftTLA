import enum SwiftTLACheckedModel.LinkedWire
import enum SwiftTLAGateCore.Gate
import struct SwiftTLACheckedModel.OperationEffects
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
/// The holder's inputs and process sites are typed operations on the same struct that owns its members.
/// Only real children need member storage. The scheduler retains the formal role and site of each turn.
extension SwiftBackend {
    /// The name of the system's checked machine.
    static let systemMachineName = "Interleaving"
    /// The name of the generated specification type.
    static let systemSpecificationName = "_SwiftTLASystem"
    /// The generated members of `system`, the model `typeName`. `own` is the compiled own part, when it has one: its
    /// members are emitted next to the system's.
    package static func systemMembers(
        _ system: WiredSystemSyntax.System, host: StructDeclSyntax, model: Model?, effects: OperationEffects?,
        receipt: (module: String, record: Gate.Record)?, own: MacroCompilation?, sites: [String: String] = [:]
    ) throws -> [DeclSyntax] {
        let links = system.members.filter(\.isLinked) + system.requirements
        let capacity = Capacity(effects: effects, receipt: receipt, links: links.map(\.handle),
                                outputs: saysOwnOutputs(system), source: host.name)
        if (!system.enabledMembers.isEmpty || system.needsEnabledReceipt) && !system.holdsOnlyOwned {
            throw SourceParseDiagnostic(message: "A selected member turn needs an entirely owned holder.", source: host.name)
        }
        let ownerQueries = own.map { system.queriesOwner || !$0.nativeEnabledActionIDs.isEmpty } ?? false
        if ownerQueries && !system.holdsOnlyOwned {
            throw SourceParseDiagnostic(message: "isEnabled on the owner needs an entirely owned model.", source: host.name)
        }
        let queries = SystemQueries(system, host: host, model: model, own: own)
        let calls = own?.calledOperations ?? [:]
        let reaching = system.own?.memberActions ?? []
        // Use the same authored processes as the held turn's parameter type.
        let hasTurnBindings = own.map { SwiftEmitter(model: $0).hasTurnBindings } ?? false
        let ownedHandles = system.members.filter { !$0.isLinked }.map(\.handle)
        let steps = system.own?.memberSteps ?? []
        let part = try own?.ownPart(owning: ownedHandles, memberSteps: steps, memberActions: reaching)
        let memberSettings = try settingsForRoles(system, receipt: receipt)
        let source = try (ownerQueries ? ownerEnabledness(own) : "")
            + heldSteps(system, receipt: receipt, host: host)
            + systemSource(system, memberSettings: memberSettings, declaration: host, sites: sites, queries: queries, calls: calls,
                                compiled: own, hasTurnBindings: hasTurnBindings, capacity: capacity)
            + linkedModelSource(system, host: host, own: own, hasTurnBindings: hasTurnBindings, capacity: capacity)
            + linkedHolderSource(system, own: own, capacity: capacity)
        guard let own, let part else {
            let surface = system.holdsOnlyOwned ? SwiftEmitter.noInputStep + "\n" : ""
            let fields = holderFields("Self", read: [], settings: system.configuration.map(\.name),
                                      members: system.members.filter { !$0.isLinked }.map(\.handle))
            return try nativeDeclarations(surface + source + "\n" + fields)
        }
        guard own.isSystemMember else {
            throw SourceParseDiagnostic(message: "The model's own state cannot be stored as a system member.", source: host.name)
        }
        var emitter = SwiftEmitter(model: part, ownerQueries: ownerQueries)
        var declarations = try emitter.ownerDeclarations(for: system)
        declarations += try emitter.ownedInitialDeclarations(for: system, memberSettings: memberSettings)
        declarations += try emitter.ownerTurnDeclarations()
        return declarations + (try nativeDeclarations(source))
    }

    /// Match only the holder's own inputs and turns. Unprojected movement
    /// stays nil so the checker tests the entire composed transition.
    private static func ownerFairnessSource(_ system: WiredSystemSyntax.System, compiled: MacroCompilation?) -> String {
        guard let compiled, !compiled.program.behavior.fairness.isEmpty else { return "" }
        return """
            @_documentation(visibility: internal)
            public static func _ownerFairness(_ _model: Model) throws -> [SwiftTLA.MachineFairnessCondition<SwiftTLA.SystemSnapshot, Action>] {
                try _model._ownerConditions().map { condition -> SwiftTLA.MachineFairnessCondition<SwiftTLA.SystemSnapshot, Action> in
                    let matches = condition.matches
                    let changes = condition.changes.map { projected
                        -> @Sendable (SwiftTLA.SystemSnapshot, SwiftTLA.SystemSnapshot) throws -> \(nativeBoolType) in
                        { before, after in
                            try projected(before._model(as: Model.self), after._model(as: Model.self))
                        }
                    }
                    return (name: "self." + condition.name, isStrong: condition.isStrong,
                            matches: { Self._ownAction($0).map(matches) ?? false }, changes: changes)
                }
            }
            """
    }

    /// Reuse the same action lift as the scheduler. A process case never enters
    /// the request surface; the generated switch binds the owner's typed case.
    private static func ownerEnabledness(_ own: MacroCompilation?) -> String {
        guard let own else { return "" }
        let inside = WiredSystemSyntax.insideCaseName(WiredSystemSyntax.ownRole)
        var cases = own.inputActions.map { operation in
            let role = WiredSystemSyntax.inputCaseName(operation.method.name)
            return "case .\(operation.action.swiftIdentifier): _selected = .`\(role)`(_action)"
        }
        for site in own.insideTurnActions {
            cases.append("case .\(site.swiftIdentifier): _selected = .`\(inside)`(_action)")
        }
        if cases.count != own.api.actions.count {
            cases.append("default: return false")
        }
        return """
            fileprivate static func _swiftTLAEnabled(_ _action: Action, on _model: Self) throws -> SwiftTLA.TLAValue.BooleanLiteralType {
                let _selected: Machine.Action
                switch _action {
                \(cases.joined(separator: "\n"))
                }
                return try Machine._ownedEnabled(_selected, on: _model)
            }

            """
    }

    /// One overload for the selected owned turns. The checked role path constructs
    /// the real machine case. It adds neither a StepInput nor a public operation.
    private static func heldSteps(
        _ system: WiredSystemSyntax.System, receipt: (module: String, record: Gate.Record)?, host: StructDeclSyntax
    ) throws -> String {
        let operation: String
        if system.needsEnabledReceipt {
            guard let receipt else {
                throw SourceParseDiagnostic(message: "Selecting a sibling's turn requires SwiftTLAGate in this target.", source: host.name)
            }
            operation = "private typealias _OwnedOperation = SwiftTLAGateRecord." + receipt.record.enabledName(module: receipt.module)
        } else {
            guard !system.enabledMembers.isEmpty else { return "" }
            operation = "private " + Gate.EnabledSite.selector(system.enabledMembers, named: "_OwnedOperation", action: "Machine.Action")
        }
        return """
            \(operation)
            private enum _OwnedSelection: Swift.Sendable { case action(_OwnedOperation) }

            private func isEnabled(_ _probe: _OwnedSelection) -> SwiftTLA.TLAValue.BooleanLiteralType {
                let _selected: Machine.Action
                switch _probe {
                case .action(let _operation): _selected = _operation.selected
                }
                do {
                    return try Machine._ownedEnabled(_selected, on: self)
                } catch {
                    Swift.preconditionFailure("isEnabled(_:) failed: \\(error)")
                }
            }

            """
    }

    private static func networkStart(_ system: WiredSystemSyntax.System) -> String {
        let receives = system.own?.checked.processes.first?.plan?.turns.contains { $0.call != nil } == true
        let delivery = receives ? """
            public static func _receive(_ response: SwiftTLA.TransitionEffectObservation,
                address: SwiftTLA.LinkedReturnAddress, on _model: inout Model) throws {
                try Model._heldReceiving(response, address: address, on: &_model)
            }
            """ : ""
        return """
            public static func _networkRoots(_ _parts: SwiftTLA.SystemModels) throws -> [Model] {
                try Model._networkRoots(_parts)
            }
            \(delivery)
            """
    }

    /// Swift needs the typed accessors in the defining module even when
    /// checking must wait for the consumer's declaration record.
    package static func ownedAccessors(_ system: WiredSystemSyntax.System, sites: [String: String]) throws -> [DeclSyntax] {
        try nativeDeclarations(ownedTakes(system, sites: sites))
    }

    private static func ownedTakes(_ system: WiredSystemSyntax.System, sites: [String: String]) -> String {
        func escaped(_ name: String) -> String { "`" + name + "`" }
        // The `_modify` accessor of an `@Owned` member's property calls this method right after a call into the member
        // returns: the model's `@Outputs` method takes each output of the call, in order, before the caller's next line.
        // The accessor cannot throw: an error of the method fails the step once the author's method returns.
        return system.members.filter { !$0.isLinked }.map { member in
            if member.isCopies {
                return copiesTakes(member, handler: system.handlers.first { $0.memberHandle == member.handle },
                                   location: sites[member.handle])
            }
            guard let handler = system.handlers.first(where: { $0.memberHandle == member.handle }) else {
                return """
                private mutating func _swiftTLATakeOutputs_\(member.handle)() { SwiftTLA._dropOwnedOutputs(&_\(member.handle)) }
                """
            }
            // What the member said is on the member, typed: each goes to the author's method as it is.
            let outbox = "_\(member.handle)._swiftTLAOutputs"
            let take = """
                SwiftTLA._observeTakenOutput(_output, of: \(outbox), from: \(String(reflecting: member.handle)),
                    handler: \(String(reflecting: handler.method)), location: \(sites[member.handle] ?? "nil"))
                do {
                    try SwiftTLA._authoredStep(\(escaped(handler.method))(_output))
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
    }

    private static func configurationSource(
        _ fields: [WiredSystemSyntax.System.ConfigurationField],
        formal: [(name: String, path: [String])], nested: [String] = [], empty: Set<String> = []
    ) -> String {
        func name(_ key: String) -> String { "`" + key + "`" }
        let inputs = fields.map { "\(name($0.name)): \($0.type)" + (empty.contains($0.name) ? " = .init()" : "") }
        let parameters = formal.map { field in
            "SwiftTLA._systemParameter(\(String(reflecting: field.name)), self." + field.path.map(name).joined(separator: ".") + ")"
        }
        return """
            /// The model's own configuration: its `let` fields without a value, from which it builds its members.
            public struct Configuration: SwiftTLA.GeneratedModelConfiguration {
                \(nested.joined(separator: "\n"))
                \(fields.map { "public let \(name($0.name)): \($0.type)" }.joined(separator: "\n"))
                public init(\(inputs.joined(separator: ", "))) {
                    \(fields.map { "self.\(name($0.name)) = \(name($0.name))" }.joined(separator: "\n"))
                }
                public static var modelCompilationIdentity: SwiftTLA.TLAValue.StringLiteralType? { nil }
                public static var fieldIdentities: [PartialKeyPath<Self>: SwiftTLA.GeneratedModelFieldIdentity] { [:] }
                public func formalParameters() throws -> SwiftTLA.TLAStateProjection {
                    try SwiftTLA._nativeFormalProjection([\(parameters.joined(separator: ",\n"))])
                }
            }

            """
    }

    private static func refinementSource(type: String, projection: String) -> String {
        """
        public static func _refinementConfiguration(of model: Model) -> \(type) {
            \(type)(\(projection))
        }
        """
    }

    /// Settings live beside the concrete specification. The checked machine
    /// keeps the path for each supplied constant in formal parameter order.
    package static func boundConfiguration(_ binding: Gate.Result.Binding) throws -> (declaration: String, refinement: String) {
        let authored = binding.declaration
        guard let header = binding.owner.header, let model = binding.owner.model else {
            throw SourceParseDiagnostic(message: "Bind a checked holder before emitting its configuration.", source: authored.name)
        }
        func name(_ field: String) -> String { "`" + field + "`" }

        typealias Field = WiredSystemSyntax.System.ConfigurationField
        var fields: [Field] = []
        var groups: [String] = []
        var empty: Set<String> = []
        var paths: Set<[String]> = []
        var projection: [String] = []
        let members = authored.memberBlock.members.enumerated()
        for (index, item) in members where header.memberRoles[index] == nil {
            guard let property = Gate.StoredProperty(item), property.setting else { continue }
            guard let annotation = property.binding.typeAnnotation else {
                throw SourceParseDiagnostic(message: "Give the setting '\(property.name)' a type.", source: property.variable)
            }
            fields.append(.init(name: property.name, type: try binding.boundType(annotation.type)))
            projection.append("\(property.name): model.\(name(property.name))")
            paths.insert([property.name])
        }
        for (index, item) in members {
            guard let supplied = header.suppliedType(at: index), let property = Gate.StoredProperty(item) else { continue }
            let role = property.name
            guard let child = binding.suppliedRoles[role], child.children.isEmpty else {
                throw SourceParseDiagnostic(message: "Resolve the supplied settings of '\(role)' first.", source: item)
            }
            let type: String
            if supplied.genericArgumentClause == nil {
                type = child.type + ".Machine.Configuration"
            } else {
                // A payload-only member has no external machine witness. Its
                // arguments are typed separately at each distinct role.
                type = "_Member_" + role
                let fieldTypes = try child.settings.map { "\($0.name): \(try binding.boundType($0.type))" }
                let storage = fieldTypes.map { "public let \($0)" }.joined(separator: "\n")
                let copies = child.settings.map { "self.\(name($0.name)) = \(name($0.name))" }.joined(separator: "\n")
                groups.append("""
                    public struct \(type): Swift.Hashable, Swift.Sendable {
                        \(storage)
                        public init(\(fieldTypes.joined(separator: ", "))) {
                            \(copies)
                        }
                    }
                    """)
            }
            if child.settings.isEmpty { empty.insert(role) }
            fields.append(.init(name: role, type: type))
            let inputs = child.settings.map { setting in
                paths.insert([role, setting.name])
                return "\(setting.name): model.\(name(role)).\(name(setting.name))"
            }
            projection.append("\(role): .init(\(inputs.joined(separator: ", ")))")
        }
        let formal = model.settings.enumerated().map { index, setting in
            (name: setting.name.tla ?? setting.name.unescapedSwift, path: binding.settingPaths[index] ?? [setting.name.unescapedSwift])
        }
        guard Set(formal.map(\.path)) == paths, formal.count == paths.count,
              binding.suppliedRoles.keys.allSatisfy({ role in fields.contains { $0.name == role } }) else {
            throw SourceParseDiagnostic(message: "Every checked setting needs its own typed configuration path.", source: authored.name)
        }
        if formal.isEmpty {
            return ("public typealias Configuration = SwiftTLA.EmptyModelConfiguration", "")
        }
        let source = configurationSource(fields, formal: formal, nested: groups, empty: empty)
        let refinement = refinementSource(type: binding.machineScope + ".Configuration", projection: projection.joined(separator: ", "))
        return (source, refinement)
    }

    package static func boundStarts(_ binding: Gate.Result.Binding) throws -> String {
        let authored = binding.declaration
        guard let header = binding.owner.header, let model = binding.owner.model else {
            throw SourceParseDiagnostic(message: "Start a complete concrete holder.", source: authored.name)
        }
        let fixed = Set<String>(model.settings.enumerated().compactMap { index, setting in
            binding.settingPaths[index] == nil ? setting.name.unescapedSwift : nil
        })
        var choices: [String] = []
        var selects: [String] = []
        var arguments: [String] = []
        var matched: Set<String> = []
        // The holder's initializer interleaves settings and supplied roles in
        // storage order. Only the complete binding identifies concrete children.
        for (index, item) in authored.memberBlock.members.enumerated() {
            guard let property = Gate.StoredProperty(item) else { continue }
            let role = property.name
            let label = property.identifier.text
            let field = "_configuration.`\(role)`"
            if let kind = header.memberRoles[index] {
                guard !kind.isLinked, let supplied = header.suppliedType(at: index),
                      let child = binding.suppliedRoles[role], child.children.isEmpty else {
                    throw SourceParseDiagnostic(message: "Resolve the owned start of '\(role)' first.", source: item)
                }
                matched.insert(role)
                if supplied.genericArgumentClause == nil {
                    let part = "_part\(selects.count)"
                    let configuration = model.settings.isEmpty ? ".init()" : field
                    choices.append("let \(part) = try \(child.type)._initialValues(configuration: \(configuration), checking: &_checking)")
                    selects.append("guard let \(part)Value = try _choices.next({ \(part) }) else { continue }")
                    arguments.append("\(label): \(part)Value")
                } else {
                    guard child.hasDirectStart else {
                        throw SourceParseDiagnostic(message: "The payload member '\(role)' needs checked startup alternatives.", source: item)
                    }
                    // Swift infers the actual payload type from the bound
                    // initializer, including nested declarations of this owner.
                    let labels = child.settings.map { "\($0.name): \(field).`\($0.name)`" }
                    arguments.append("\(label): .init(\(labels.joined(separator: ", ")))")
                }
            } else if property.setting, fixed.contains(role) {
                matched.insert(role)
                arguments.append("\(label): \(field)")
            }
        }
        guard matched == fixed.union(binding.suppliedRoles.keys),
              !model.fields.contains(where: {
                  if case .state = $0.storage, case .anyOf = $0.start { return true }
                  return false
              }) else {
            throw SourceParseDiagnostic(message: "Resolve every initial setting and choice of this holder.", source: authored.name)
        }
        let root = "Model(" + arguments.joined(separator: ", ") + ")"
        let starts = selects.isEmpty ? "let result: [Model] = [\(root)]" : """
            let _choices = SwiftTLA._InitialChoices(checking: true)
            var result: [Model] = []
            repeat {
                _choices.begin()
                \(selects.joined(separator: "\n"))
                result.append(\(root))
            } while _choices.advance()
            """
        return """
            public static func _ownedInitialValues(configuration _configuration: Configuration,
                                                   checking _checking: inout SwiftTLA._FixedConfiguration?) throws -> [Model] {
                \(choices.joined(separator: "\n"))
                \(starts)
                try _checking?.checkHolder(Self.self, starts: result) { $0 }
                return result
            }
            """
    }

    /// Share the bound configuration between initial choice enumeration and
    /// the member descriptor. A supplied model contributes its settings only.
    private static func settingsForRoles(
        _ system: WiredSystemSyntax.System, receipt: (module: String, record: Gate.Record)?
    ) throws -> [String: String] {
        let fields = Set(system.configuration.map(\.name))
        var settings: [String: String] = [:]
        for member in system.members {
            guard let arguments = member.configuration else { continue }
            if arguments.contains(where: { if case .projected = $0.value { true } else { false } }) {
                guard let receipt else {
                    throw SourceParseDiagnostic(message: "Building '\(member.handle)' needs its bound settings.", source: member.site)
                }
                let field = receipt.record.settingName(module: receipt.module, member: member.handle)
                settings[member.handle] = "try SwiftTLAGateRecord.\(field)(_configuration)"
            } else {
                let values = arguments.map { $0.swift(reading: "_configuration", fields: fields) }
                settings[member.handle] = "\(member.typeName).Configuration(\(values.joined(separator: ", ")))"
            }
        }
        return settings
    }

    /// One offer per role, in declaration order. The initializer receives the
    /// chosen child values instead of constructing defaults and replacing them.
    static func initialValuesSource(
        _ system: WiredSystemSyntax.System, memberSettings: [String: String], ownerStart: (String) throws -> String? = { _ in nil }
    ) throws -> String {
        let configuration = system.configuration.isEmpty ? "SwiftTLA.EmptyModelConfiguration" : "Configuration"
        // A linked product has already selected the real child occurrences.
        // Consume them at the same authored initialization sites as owned choices.
        let reads = system.members.enumerated().map { index, member in
            let read = member.isCopies ? (member.isLinked ? "linkedCopies" : "copies") : "model"
            return "_\(member.handle): try _parts.\(read)(\(index), as: \(member.typeName).Machine.self)"
        }
        let settings = system.configuration.isEmpty ? ".init()" : "try _parts._configuration(as: Configuration.self)"
        let selected = "guard let _members = try _select(_choices) else { continue }"
        let start: String
        if let initial = try ownerStart(selected) {
            start = initial
        } else {
            let inputs = system.configuration.map { "\($0.name): _configuration.`\($0.name)`" }.joined(separator: ", ")
            start = """
            \(selected)
            result.append(SwiftTLA._withInitialBindings([], members: _members) { Self(\(inputs)) })
            """
        }
        let construction = """
            fileprivate static func _networkRoots(_ _parts: SwiftTLA.SystemModels) throws -> [Self] {
                let _members = _SwiftTLAInitialMembers(\(reads.joined(separator: ", ")))
                return try _holderStarts(configuration: \(settings)) { _ in _members }
            }

            private static func _holderStarts(configuration _configuration: \(configuration),
                selecting _select: (SwiftTLA._InitialChoices) throws -> _SwiftTLAInitialMembers?) throws -> [Self] {
                var result: [Self] = []
                let _choices = SwiftTLA._InitialChoices(checking: true)
                repeat {
                    _choices.begin()
                    \(start)
                } while _choices.advance()
                return result
            }
            """
        guard system.holdsOnlyOwned else {
            return "public static var _hasLinkedMembers: \(nativeBoolType) { true }\n" + construction
        }
        var domains: [String] = []
        var selections: [String] = []
        var argumentsForRoles: [String] = []
        var remaining: [String] = []
        for (index, member) in system.members.enumerated() {
            if member.isCopies {
                domains.append("try \(member.typeName).Machine._requireOwnedCopyStart(role: \(String(reflecting: member.handle)))")
                argumentsForRoles.append("_\(member.handle): [:]")
                continue
            }
            let input = memberSettings[member.handle] ?? ".init()"
            let load = "try \(member.typeName)._initialValues(configuration: \(input), checking: &_checking)"
            domains.append("""
                var _part\(index): [\(member.typeName)]?
                func _offers\(index)() throws -> [\(member.typeName)] {
                    if let _part\(index) { return _part\(index) }
                    let _values = \(load)
                    _part\(index) = _values
                    return _values
                }
                """)
            selections.append("guard let _chosen\(index) = try _choices.next(_offers\(index)) else { return nil }")
            remaining.append("if _part\(index) == nil { _ = try _offers\(index)() }")
            argumentsForRoles.append("_\(member.handle): _chosen\(index)")
        }
        let selection = selections.joined(separator: "\n") + "\nreturn _SwiftTLAInitialMembers("
            + argumentsForRoles.joined(separator: ", ") + ")\n"
        let links = system.members.map { "\($0.typeName)._hasLinkedMembers" }.joined(separator: " || ")
        return """
            \(construction)
            @_documentation(visibility: internal)
            public static var _hasLinkedMembers: \(nativeBoolType) { \(links) }
            @_documentation(visibility: internal)
            public static func _initialValues(configuration _configuration: \(configuration)) throws -> [Self] {
                var _checking: SwiftTLA._FixedConfiguration?
                return try _initialValues(configuration: _configuration, checking: &_checking)
            }
            @_documentation(visibility: internal)
            public static func _initialValues(configuration _configuration: \(configuration),
                                              checking _checking: inout SwiftTLA._FixedConfiguration?) throws -> [Self] {
                \(domains.joined(separator: "\n"))
                let result = try _holderStarts(configuration: _configuration) { _choices in
                    \(selection)
                }
                // An empty domain must not hide a disjoint fixed assumption.
                \(remaining.joined(separator: "\n"))
                try _checking?.checkHolder(_SwiftTLASystem.self, starts: result) { $0 }
                return result
            }
            """
    }

    private static func performSource(_ system: WiredSystemSyntax.System, owner: String) -> String {
        guard let own = system.own, !own.actions.isEmpty else { return "" }
        return """
            guard let _request = \(owner)._stepInput(_action) else { throw SwiftTLA.SystemMachineError.memberMismatch }
            _ = try _model._performStep(_request)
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
    private static func linkedDeclarations(_ system: WiredSystemSyntax.System,
                                           links: [WiredSystemSyntax.System.Member],
                                           layout: LinkedWire.Layout) -> [String] {
        zip(links, layout.endpoints).map { member, endpoint in
            let handler = system.handlers.first { $0.memberHandle == member.handle }
            let injected = (layout.routes.sources[endpoint.role] ?? []).map { $0.caller + "." + $0.requirement }
            let reply = handler.map { String(reflecting: $0.method) } ?? "nil"
            let returns = endpoint.answers ? "_awaits_\(member.handle)" : "false"
            let dropped = (handler?.dropped ?? []).map { String(reflecting: $0) }.joined(separator: ", ")
            var producers = system.sendSites[member.handle] ?? []
            if layout.calls.contains(member.handle) { producers.append("self") }
            let sources = (producers + injected).map { String(reflecting: $0) }.joined(separator: ", ")
            return """
            SwiftTLA.SystemLink(role: \(String(reflecting: member.handle)), producers: [\(sources)], receives: \(endpoint.receives),
                handler: \(reply), dropped: [\(dropped)], capacity: \(member.capacity), returns: \(returns),
                operations: _operations_\(member.handle))
            """
        }
    }

    /// Swift permits stored static tables only on nongeneric declarations.
    private static func systemGeneric(_ name: String, _ type: String, _ value: String, generic: Bool) -> String {
        generic ? "public static var \(name): \(type) { \(value) }" : "public static let \(name): \(type) = \(value)"
    }

    private struct WireSource {
        let route: LinkedWire
        var handle: String { route.role }
        var output: Bool {
            if case .input = route { return false }
            return true
        }
        let box: Int
        let copyType: String?
        let delivery: String
        let expression: String
        let condition: String?
    }

    /// The root value already stores its state, control and outputs. Bind its typed
    /// cases here without registering another executable member for the same value.
    private static func directOwnerSource(_ system: WiredSystemSyntax.System, compiled: MacroCompilation,
                                          actionCount: Int) throws -> String {
        let emitter = SwiftEmitter(model: compiled)
        var cases: [String] = []
        var inputs: [String] = []
        for (api, method) in compiled.inputActions {
            let name = WiredSystemSyntax.inputCaseName(method.name)
            cases.append("case .`\(name)`(let value): guard case .\(api.swiftIdentifier) = value else { return nil }; return value")
            let formal = compiled.program[api.compiledAction].renderedName
            inputs.append("\(String(reflecting: formal)): \(String(reflecting: method.name))")
        }
        let inside = WiredSystemSyntax.insideCaseName(WiredSystemSyntax.ownRole)
        if !compiled.insideTurnActions.isEmpty {
            let turns = compiled.insideTurnActions.map { ".\($0.swiftIdentifier)" }.joined(separator: ", ")
            let other = compiled.insideTurnActions.count == compiled.api.actions.count
                && compiled.surface.actionCases.count <= compiled.api.actions.count ? "" : "default: return nil"
            cases.append("""
            case .`\(inside)`(let value):
                switch value {
                case \(turns): return value
                \(other)
                }
            """)
        }
        let fields = compiled.api.variables.map { "\($0.argumentLabel): _model.\($0.swiftIdentifier)" }.joined(separator: ", ")
        let location = compiled.surface.actionLocations.isEmpty ? "" : """
            public static func _ownerLocation(_ name: String) -> SwiftTLA.AuthoredBranchLocation? {
                Model._actionLocations[name]
            }
            """
        let reply = compiled.inputActions.contains { emitter.returnsValue($0.method.name) } ? """
            public static func _ownerReplies(_ action: OwnAction) -> Bool { Model._hasReply(action) }
            """ : ""
        let call = cases.isEmpty ? "" : """
            public static func _ownAction(_ action: Action) -> OwnAction? {
                switch action {
                \(cases.joined(separator: "\n"))
                \(cases.count < actionCount ? "default: return nil" : "")
                }
            }
            public static func _ownerCall(_ action: OwnAction) throws -> SwiftTLA.FormalActionCall {
                try Model._formalCall(for: action)
            }
            public static func _ownerLabels(_ action: OwnAction) -> [String] {
                Model._systemFormalLabels(for: action)
            }
            """
        let dispatch = compiled.inputActions.map { api, method in
            let name = WiredSystemSyntax.inputCaseName(method.name)
            return "if case .\(api.swiftIdentifier) = _own { try _visit(.`\(name)`(_own)) }"
        }
        let visit = dispatch.isEmpty ? "" : """
            public static func _visitOwnerInputs(_ model: Model, _ _visit: (Action) throws -> Void) throws {
                try Model._visitActionCandidates(model: .success(model)) { _own in
                    \(dispatch.joined(separator: "\n"))
                }
            }
            """
        let positions = system.own.map { Gate.NativeStorage($0.view, checked: $0.storage).positions } ?? []
        let finished = positions.map { position in
            position.family != nil ? "model.\(position.storage).values.allSatisfy { $0 == .finished }"
                : "model.\(position.storage) == .finished"
        }.joined(separator: " && ")
        let completion = positions.isEmpty ? "" : """
            public static func _ownerFinished(_ model: Model) -> Bool { \(finished) }
            """
        return """
            \(visit)
            \(completion)
            public static var _ownerInputs: [String: String] { [\(inputs.isEmpty ? ":" : inputs.joined(separator: ", "))] }
            public static var _ownerTurnCount: Int { \(compiled.insideTurnActions.count) }
            public static var _ownerChecksDeadlock: Bool { \(compiled.program.behavior.checkDeadlock) }
            \(call)
            \(location)
            \(reply)
            \(emitter.embeddedPositionDeclaration(named: "_ownerPosition"))
            \(emitter.embeddedLocalDeclaration(named: "_ownerLocals"))
            public static func _ownerFields(_ _model: Model) -> [(name: String, value: String)] {
                Model.State(\(fields))._nativeReportFieldList
            }
            public static func _ownerProjection(_ _model: Model, exported: Bool) throws -> SwiftTLA.TLAStateProjection {
                try SwiftTLA._heldFormal(Model.self, _model, omittingHolderOutputs: exported)
            }
            """
    }

    private static func systemSource(_ system: WiredSystemSyntax.System, memberSettings: [String: String],
                                     declaration: StructDeclSyntax,
                                     sites: [String: String], queries: SystemQueries, calls: [String: Set<String>],
                                     compiled: MacroCompilation?,
                                     hasTurnBindings: Bool, capacity: Capacity) throws -> String {
        let host = declaration.name
        let typeName = host.text
        let specification = systemSpecificationName, checked = systemMachineName
        func name(_ identifier: String) -> String { "`" + identifier + "`" }
        // Generated code reaches a member through its storage, `_name`: a `@Linked` member's property locks its getter,
        // and an `@Owned` member's property hands the outputs of a call to the model's `@Outputs` method.
        func storage(_ handle: String) -> String { "_" + handle }
        // The boxes: the own part first, then the members, each with the machine that a step of the box runs.
        let ownRole = WiredSystemSyntax.ownRole
        let boxes = system.members.map { (handle: $0.handle, machine: $0.typeName + ".Machine") }
        let actions = (system.own == nil ? [] : [(handle: ownRole, machine: typeName)]) + boxes
        let index = Dictionary(uniqueKeysWithValues: boxes.enumerated().map { ($0.element.handle, $0.offset) })
        // A dictionary of copies is one box: its state is every copy's machine, by id.
        let copies = Set(system.members.filter(\.isCopies).map(\.handle))
        let machineOf = Dictionary(uniqueKeysWithValues: actions.map { ($0.handle, $0.machine) })

        // A parent with only handlers still sends. Give it a separate sender after the last stored box.
        let parent = boxes.count
        func position(_ handle: String) throws -> Int {
            guard let box = index[handle] else {
                throw SourceParseDiagnostic(message: "No member named '\(handle)' owns this route.", source: host)
            }
            return box
        }
        var wires: [WireSource] = []
        func addWire(_ route: LinkedWire, _ delivery: String, condition: String? = nil,
                     constructor: (Int) -> String) throws {
            let handle = route.role
            let box = try position(handle)
            let copy = system.members.first(where: { $0.handle == handle && $0.isCopies })
            let expression = constructor(box)
            let bound = copy.map { "SwiftTLA.SystemWire.copies(\($0.typeName).self) { _id in \(expression) }" }
            wires.append(WireSource(route: route, box: box, copyType: copy?.typeName, delivery: delivery,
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
                method: \(String(reflecting: handler.method)), location: \(sites[handler.memberHandle] ?? "nil"),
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
            hasOwnSteps: system.own != nil || !system.handlers.isEmpty, routes: .init(transfers), calls: Set(calls.keys))
        let roles = Dictionary(uniqueKeysWithValues: system.members.map { ($0.handle, $0) })
        // A service may offer both returning and one-way operations. Its
        // capability alone says nothing about which a bound client uses.
        // Follow each actual requirement through forwarded bindings.
        var returnSites: [String] = []
        let recipients = Set(layout.endpoints.filter(\.answers).map(\.role))
        for role in links + system.requirements {
            let forwarded = try (layout.routes.sources[role.handle] ?? []).map { binding in
                guard let caller = roles[binding.caller] else {
                    throw SourceParseDiagnostic(message: "No caller for this requirement.", source: role.site)
                }
                return (caller.typeName + "." + specification, binding.requirement)
            }
            if role.requiresLink || recipients.contains(role.handle) {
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
                try addWire(wire, delivery) { box in
                    """
                    SwiftTLA.SystemWire(from: \(box), \(member.typeName).Machine.self,
                        method: \(String(reflecting: handler.method)), location: \(sites[handler.memberHandle] ?? "nil"),
                        handler: { _model, _output in
                            try SwiftTLA._authoredStep(_model.\(name(handler.method))(_output\(many ? ", from: _id" : "")))
                        },
                        dropping: [\(handler.dropped.map { String(reflecting: $0) }.joined(separator: ", "))],
                        capacity: \(member.capacity), delivery: .\(name(delivery))\(many ? "(_id)" : ""))
                    """
                }
            case .input:
                let receive = SystemFormalNames.deliveryStepName(from: ownRole, effect: "_send_" + handle)
                try addWire(wire, receive) { box in
                    """
                    SwiftTLA.SystemWire(sendingTo: \(box), \(member.typeName).Machine.self, from: \(parent),
                        role: \(String(reflecting: handle)), capacity: \(member.capacity),
                        \(many ? "copy: _id, " : "")delivery: .\(name(receive))\(many ? "(_id)" : ""))
                    """
                }
            case .reply:
                try addWire(wire, delivery, condition: "_awaits_\(handle)") { box in
                    """
                    SwiftTLA.SystemWire<\(specification)>(
                        returningFrom: \(box), capacity: \(member.capacity), delivery: .\(name(delivery)))
                    """
                }
            }
        }
        // A linked member's output runs the receiver's checked handler in the same step.
        let sendsOnLinks = system.members.contains(where: \.isLinked) || !system.requirements.isEmpty
        let turns = compiled?.insideTurnActions ?? []
        var mostSends: [String] = []
        for action in sendsOnLinks ? system.own?.actions ?? [] : [] {
            mostSends.append("if case .\(name(WiredSystemSyntax.inputCaseName(action))) = _action { "
                + "return \(try capacity.gates(action)) }")
        }
        // An owned member's output handler can send on a link from an own turn. Even a quiet branch waits for room.
        if sendsOnLinks, !turns.isEmpty {
            let inside = name(WiredSystemSyntax.insideCaseName(ownRole))
            for (offset, turn) in turns.enumerated() {
                mostSends.append("if case .\(inside)(.\(turn.swiftIdentifier)) = _action { "
                    + "return \(try capacity.turnGates(offset + 1)) }")
            }
        }
        for wire in wires where wire.output && sendsOnLinks && outputs.contains(where: { $0.memberHandle == wire.handle }) {
            mostSends.append("if case .\(name(wire.delivery)) = _action { "
                + "return \(try capacity.gates("$" + wire.handle + ".outputs")) }")
        }
        let mostSendsSource = mostSends.isEmpty ? "" : """
            public static func _mostSends(_ _action: Action) -> [SwiftTLA.TLAValue.StringLiteralType: SwiftTLA.TLAValue.IntegerLiteralType]? {
                \(mostSends.joined(separator: "\n"))
                return nil
            }
            """
        var surface = WiredActionSurface()
        for wire in wires {
            let delivery = wire.delivery
            if let type = wire.copyType {
                surface.actionCases.append("case \(name(delivery))(SwiftTLA.MemberID<\(type)>)")
                surface.descriptions.append("case .\(name(delivery))(let id): \"\(delivery)(\\(id))\"")
            } else {
                surface.actionCases.append("case \(name(delivery))")
                surface.descriptions.append("case .\(name(delivery)): \(String(reflecting: delivery))")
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
        for box in actions {
            surface.inside(box.handle, machine: box.machine, index: box.handle == ownRole ? nil : try position(box.handle),
                           copies: copies.contains(box.handle))
        }
        var passthroughs: [String] = []
        // The system's own effect family, from the same lines: `_systemOutput` gives an `Effect` only for a name that is
        // no action of the member, and `_Payload` gives its values only for an effect. A probe of each line tells the
        // family's `_EveryEffect` whether the name is an effect, which a model holding the system must name.
        var effects: [String] = [], payloads: [String] = [], probes: [String] = [], everyName: [String] = []
        var outputProbes: [String] = [], outputCases: [String] = [], outputReads: [String] = [], outputEquals: [String] = []
        for (line, passthrough) in system.passthroughs.enumerated() {
            let member = machineOf[passthrough.memberHandle] ?? passthrough.memberHandle
            let publicName = name(passthrough.publicName), probe = "_Probe_\(line)_\(passthrough.publicName)"
            let operation = passthrough.memberHandle == ownRole
                ? compiled?.inputActions.first { $0.method.name == passthrough.name } : nil
            let (entry, input, unwrap) = surface.input(member, operation: passthrough.name, as: passthrough.publicName,
                ownArguments: operation.map { $0.action.bindings.contains(where: \.isPublic) })
            if operation != nil { continue }
            if passthrough.memberHandle != ownRole {
                passthroughs.append("""
                SwiftTLA.SystemPassthrough(member: \(try position(passthrough.memberHandle)), \(member).self, \(entry),
                    written: \(String(reflecting: passthrough.name)), name: \(String(reflecting: passthrough.publicName)),
                    action: Action.\(name(input)), memberAction: \(unwrap))
                """)
            }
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
        let everyEffect = actions.filter { !handled.contains($0.handle) }.map { member in
            let names = system.passthroughs.filter { $0.memberHandle == member.handle }.map(\.name)
            return """
            /// Every effect of `\(member.handle)` is taken: by a method that handles its outputs, or as an output of the model's own.
            private enum \(name("_EveryEffectOf_" + member.handle)): \(member.machine).SystemEffects._EveryEffect {
                \(names.map { "typealias \(name($0)) = SwiftTLA.SystemNamed" }.joined(separator: "\n"))
            }
            """
        }

        var ownProperties = system.claims.compactMap { claim -> String? in
            if case .assumption = claim.kind { return nil }
            if case .constraint = claim.kind { return nil }
            if case .refinement(_, _, _, let formalName) = claim.kind { return formalName }
            return claim.name
        }
        // A model with a queue has the built-in queue claims.
        let queued = !wires.isEmpty
        if queued { ownProperties += [SystemFormalNames.overfillCheckName, SystemFormalNames.unacceptedCheckName] }
        let propertyCases = ownProperties.map { "case \(name($0))" }
            + boxes.map { "case \(name($0.handle))(\($0.machine).Property)" }

        let memberConfigurations = memberSettings.mapValues { "configuration: { _configuration in \($0) }," }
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
            """
            SwiftTLA.SystemOutputSite(from: \(try position(handler.memberHandle)),
                method: \(String(reflecting: handler.method)), location: \(sites[handler.memberHandle] ?? "nil"))
            """
        }
        let actionConstraints = system.actionConstraints.map { constraint in
            let method = constraint.check.name.unescapedSwift
            let label = constraint.check.name.tla ?? method
            return "(name: \(String(reflecting: label)), observesSystem: \(constraint.observesSystem), "
                + "allows: { $0.\(name(method))(next: $1) })"
        }
        var assumptions: [String] = []
        var constraints: [String] = []
        var temporalSelections: [String] = []
        let claims = system.claims.enumerated().compactMap { index, claim -> String? in
            let temporal = ".temporal(.\(name(claim.name)), name: \(String(reflecting: claim.name)), "
                + "observesSystem: \(claim.observesSystem)"
            switch claim.kind {
            case .assumption:
                assumptions.append("(name: \(String(reflecting: claim.formalName)), holds: { $0.\(name(claim.name)) })")
                return nil
            case .constraint:
                let read = system.needsOwnerProbe(claim)
                    ? "try SwiftTLA._withAuthoredEnablednessInPlace({ (_action: OwnAction, _start: Model) in "
                        + "try Model._swiftTLAEnabled(_action, on: _start) }) { _model.\(name(claim.name)) }"
                    : "_model.\(name(claim.name))"
                constraints.append("(name: \(String(reflecting: claim.formalName)), observesSystem: \(claim.observesSystem), "
                    + "holds: { _model in \(read) })")
                return nil
            case .invariant:
                return ".invariant(.\(name(claim.name)), name: \(String(reflecting: claim.formalName)), "
                    + "swiftName: \(String(reflecting: claim.name)), observesSystem: \(claim.observesSystem)) { Self._readInvariant\(index)($0) }"
            case .move:
                return ".move(.\(name(claim.name)), name: \(String(reflecting: claim.formalName)), "
                    + "swiftName: \(String(reflecting: claim.name)), observesSystem: \(claim.observesSystem)) { $0.\(name(claim.name)) }"
            case .reachable:
                return ".reachable(.\(name(claim.name)), name: \(String(reflecting: claim.name)), "
                    + "observesSystem: \(claim.observesSystem)) { $0.\(name(claim.name)) }"
            case .temporal:
                guard let observation = claim.observation else { return nil }
                let selection: String
                if observation.selections.isEmpty {
                    selection = ""
                } else {
                    let method = "_swiftTLASelection\(index)"
                    temporalSelections.append("""
                        fileprivate func \(method)() -> [any Sendable] {
                            [\(observation.selections.joined(separator: ", "))]
                        }
                        """)
                    selection = ", selections: { $0.\(method)() }"
                }
                return "\(temporal), shape: \(observation.shape)\(selection)) { $0.\(name(claim.name)) }"
            case .marked(let word, _, perId: true):
                return "\(temporal), eachId: { .\(word)($0) }) { $0.\(name(claim.name)) }"
            case .marked(let word, let source, perId: false):
                let start = source.map { "$0.\(name($0)), " } ?? ""
                let scopes = source == nil ? ".state" : ".state, .state"
                return "\(temporal), shape: .\(word)(\(scopes))) { .\(word)(\(start)$0.\(name(claim.name))) }"
            case .refinement(let target, let behavior, let roles, let formalName):
                let fields = roles.keys.sorted().map { "\(String(reflecting: $0)): \(String(reflecting: roles[$0]!))" }
                let dictionary = fields.isEmpty ? "[:]" : "[" + fields.joined(separator: ", ") + "]"
                return ".refinement(.\(name(formalName)), name: \(String(reflecting: formalName)), swiftName: \(String(reflecting: claim.name)), "
                    + "target: \(target).Machine.self, "
                    + "behavior: .\(behavior.rawValue), roles: \(dictionary)) { $0.\(name(claim.name)) }"
            }
        }
        func list(_ entries: [String]) -> String { entries.isEmpty ? "" : "\n" + entries.joined(separator: ",\n") + "\n" }
        // A network already owns the complete state. Read each box in slot order.
        // Never construct a partial owner and overwrite the children it initialized.
        let configured = !system.configuration.isEmpty
        let reads = boxes.enumerated().map { slot, member in
            let many = copies.contains(member.handle)
            let read = many ? (linkedHandles.contains(member.handle) ? "linkedCopies" : "copies") : "model"
            var value = "try _models.\(read)(\(slot), as: \(member.machine).self)"
            if linkedHandles.contains(member.handle) {
                let storage = many ? "LinkedCopies" : "LinkedDoor"
                value = "SwiftTLA.\(storage)(\(value), role: \(String(reflecting: member.handle)))"
            }
            return "_system.\(name(storage(member.handle))) = \(value)"
        }
        let formal = system.configuration.map { (name: $0.name, path: [$0.name]) }
        let projection = system.configuration.map { "\($0.name): model.\(name($0.name))" }.joined(separator: ", ")
        let refinementConfiguration = configured ? refinementSource(type: "Configuration", projection: projection) : ""
        let startConfiguration = configured ? "Configuration" : "SwiftTLA.EmptyModelConfiguration"
        let ownedStarts = system.holdsOnlyOwned ? """
            public static func _ownedInitialValues(configuration: \(startConfiguration),
                                                   checking: inout SwiftTLA._FixedConfiguration?) throws -> [Model] {
                try Model._initialValues(configuration: configuration, checking: &checking)
            }
            """ : ""
        let configurationType = configured ? configurationSource(system.configuration, formal: formal) : ""
        // The own part's actions and effects, as a `Wire` with an own end names them.
        let ownTypes = system.own == nil ? "" : """
            public typealias OwnAction = \(typeName).Action
            public typealias OwnEffect = \(typeName).SystemEffects.Effect
            """
        // A dictionary client can only use supplied links. The actual key
        // belongs to the caller, even when the target is itself a copy.
        let callers = system.requirements.map { "_model._\($0.handle)._bindCaller(_id)" }
        let supplied = Set(system.requirements.map(\.handle))
        let forwardedCallers = system.members.compactMap { member -> String? in
            // Only a scalar owned child acts for its enclosing caller. A copy binds its own ID.
            guard !member.isLinked, !member.isCopies,
                  member.bindings.contains(where: { supplied.contains($0.target) }) else { return nil }
            return "\(member.typeName).Machine._bindCaller(&_model.\(name(storage(member.handle))), id: _id)"
        }
        let requirements = system.requirements.map { String(reflecting: $0.handle) }
        let bindings = try layout.routes.bindings.map { link in
            let box = try position(link.caller)
            return "SwiftTLA.SystemLinkReference(box: \(box), requirement: \(String(reflecting: link.requirement)), "
                + "target: \(String(reflecting: link.target)))"
        }
        let stores = boxes.enumerated().map { position, member in
            copies.contains(member.handle)
                ? "try _models.storedCopies(\(position), as: \(member.machine).self, _model.\(name(storage(member.handle))), bindings: _bindings)"
                : "try _models.stored(\(position), as: \(member.machine).self, _model"
                + ".\(name(storage(member.handle))))"
        }
        let ownAction = system.own == nil ? "Never" : "OwnAction"
        // A tuple of values is not `Equatable`: each case compares its values. An `Output` with no case gets Swift's.
        let outputEquality = outputCases.isEmpty ? "" : "public static func == (lhs: Self, rhs: Self) -> SwiftTLA.TLAValue.BooleanLiteralType {\n"
            + outputEquals.joined(separator: "\n") + "\nreturn false\n}"
        // A model whose outputs are all its own leaves them as its own `@Outputs` enum, as a model without members
        // does: a model holding it switches over that enum in its `@Outputs` method.
        let ownOutputsOnly = system.own != nil && system.passthroughs.allSatisfy { $0.memberHandle == ownRole }
        let effectFamily = ownOutputsOnly ? "public typealias SystemEffects = Model.SystemEffects" : """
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
            """
        let outputDeclaration = ownOutputsOnly ? """
            public typealias Output = \(compiled?.effectsType.map { $0 + ".Declaration" } ?? "Never")
            public static func output(_ _request: SwiftTLA.TransitionEffectObservation) throws -> Output {
                \(compiled?.effectsType.map { "try \($0)._output(_request)" } ?? "throw SwiftTLA.TransitionEffectError.invalidRequest")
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

        let ownedTakes = ownedTakes(system, sites: sites)

        let loading = """
            public static func load(_ _models: SwiftTLA.SystemModels) throws -> \(typeName) {
                var _system = try _models._root(as: Model.self)
                \(reads.joined(separator: "\n"))
                \(observed.loads)
                return _system
            }
            """
        func table(_ name: String, _ type: String, _ value: String) -> String {
            systemGeneric(name, type, value, generic: declaration.genericParameterClause != nil)
        }
        let owner = try compiled.map { try directOwnerSource(system, compiled: $0, actionCount: surface.descriptions.count) } ?? ""
        return observed.declarations + configurationType + ownedTakes + "\n" + """
        /// The machine of the system: checked, every order of its members' own steps and of the deliveries on its wires;
        /// run, the order the engine model `SystemScheduling` picks.
        public typealias \(checked) = SwiftTLA.SystemMachine<\(specification)>

        /// The machine of the system, as a model holding it names it.
        public typealias Machine = \(checked)

        \(queries.owner)
        \(system.own != nil ? "" : try initialValuesSource(system, memberSettings: memberSettings))
        \(temporalSelections.joined(separator: "\n"))

        public enum \(specification): SwiftTLA.SystemSpecification, \(queries.conformances) {
            \(queries.specification)
            public typealias Model = \(typeName)
            public static var _hasLinkedMembers: \(nativeBoolType) { Model._hasLinkedMembers }
            \(mostSendsSource)
            public typealias Gateway = any \(typeName).Services
            \(configured ? "public typealias Configuration = \(typeName).Configuration" : "")
            \(refinementConfiguration)
            \(ownedStarts)
            \(networkStart(system))
            \(ownTypes)
            \(owner)

            \(effectFamily)

            /// What leaves the model, as an application receives it: one case for each own output and each
            /// passed-through output, by its public name, with the output's values (one value is itself, more are a
            /// tuple). A passed-through action is a case whose value is `Never`: no output is one, and a `switch`
            /// leaves it out.
            \(outputDeclaration)

            \(surface.source(propertyCases: propertyCases, ownProperties: ownProperties,
                extraProperties: specification + ".memberProperties"))

            public static var name: Swift.String { \(String(reflecting: typeName)) }

            \(table("members", "[SwiftTLA.SystemMember<\(specification)>]", "[\(list(members))]"))

            \(returnSites.joined(separator: "\n"))
            public static var _requirements: [String] { [\(list(requirements))] }
            \(ownerFairnessSource(system, compiled: compiled))
            \(!system.holdsOnlyOwned && !turns.isEmpty ? wholeTurns(on: typeName, turns: turns, hasTurnBindings: hasTurnBindings) : "")
            public static var _bindings: [SwiftTLA.SystemLinkReference] { [\(list(bindings))] }
            public static var _links: [SwiftTLA.SystemLink] {
                [\(list(linkedDeclarations(system, links: links, layout: layout)))]
            }
            public static var _outputSites: [SwiftTLA.SystemOutputSite<Self>] { [\(list(outputSites))] }

            \(table("wires", "[SwiftTLA.SystemWire<\(specification)>]", "\(wireArray)"))
            \(table("handlers", "[SwiftTLA.SystemHandler<\(specification)>]", "[\(list(handlers))]"))
            public static var ownedOutputGraph: SwiftTLA.OwnedOutputGraph { \(typeName)._swiftTLAOutputGraph }
            public static var _valueSymmetry: SwiftTLA.ValueSymmetryRecord? { \(typeName)._swiftTLAValueSymmetry }

            \(table("passthroughs", "[SwiftTLA.SystemPassthrough<\(specification)>]", "[\(list(passthroughs))]"))

            \(everyEffect.joined(separator: "\n\n"))

            \(table("claims", "[SwiftTLA.SystemClaim<\(specification)>]", "[\(list(claims))]"))
            \(table("_assumptions", "[SwiftTLA.SystemAssumption<\(typeName)>]", "[\(list(assumptions))]"))
            \(table("_stateConstraints", "[SwiftTLA.SystemStateConstraint<\(typeName)>]", "[\(list(constraints))]"))
            \(table("_actionConstraints", "[SwiftTLA.SystemActionConstraint<\(typeName)>]", "[\(list(actionConstraints))]"))

            public static var queueOverfill: Property? { \(queued ? "." + name(SystemFormalNames.overfillCheckName) : "nil") }
            public static var unacceptedMessage: Property? { \(queued ? "." + name(SystemFormalNames.unacceptedCheckName) : "nil") }

            \(loading)

            \(callers.isEmpty ? "" : """
            public static func bindCaller<Caller>(_ _model: inout \(typeName), id _id: SwiftTLA.MemberID<Caller>) {
                \((callers + forwardedCallers).joined(separator: "\n"))
            }

            """)
            \(saysOwnOutputs(system) ? """
            public static func _said(_ _model: inout \(typeName)) -> [SwiftTLA.TransitionEffectObservation] {
                defer { _model._swiftTLAOutputs._said.removeAll() }
                return SwiftTLA._heldOutputs(_model._swiftTLAOutputs)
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
    /// Finish newly inserted copies and deliver each copy's outputs by id.
    static func copiesTakes(
        _ member: WiredSystemSyntax.System.Member, handler: WiredSystemSyntax.Handler?, location: String?
    ) -> String {
        let machine = member.typeName + ".Machine", storage = "_" + member.handle
        guard let handler else {
            return """

                private mutating func _swiftTLATakeOutputs_\(member.handle)() {
                    for _index in \(storage).indices {
                        let _id = \(storage).keys[_index]
                        \(machine)._bindCaller(&\(storage).values[_index], id: _id)
                        \(storage).values[_index]._swiftTLAStartCopy()
                        SwiftTLA._dropOwnedOutputs(&\(storage).values[_index])
                    }
                }
                """
        }
        // Each copy's outputs go to the author's method with the copy's id, the copies in the order of their ids.
        return """

            private mutating func _swiftTLATakeOutputs_\(member.handle)() {
                for _id in SwiftTLA._sortedCopyIDs(\(storage).keys) {
                    \(machine)._bindCaller(&\(storage)[_id]!, id: _id)
                    \(storage)[_id]!._swiftTLAStartCopy()
                    guard !\(storage)[_id]!._swiftTLAOutputs._said.isEmpty else { continue }
                    let _said = \(storage)[_id]!._swiftTLAOutputs._said
                    \(storage)[_id]!._swiftTLAOutputs._said.removeAll(keepingCapacity: true)
                    for _output in _said {
                        SwiftTLA._observeTakenOutput(_output, of: \(storage)[_id]!._swiftTLAOutputs,
                            from: \(String(reflecting: member.handle)), handler: \(String(reflecting: handler.method)),
                            location: \(location ?? "nil"), copy: _id.description)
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
            let delivery = name(wire.route.deliveryCase)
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
    static func inPlaceStepSource(_ system: WiredSystemSyntax.System, hasTurnBindings: Bool) -> (take: [String], apply: String) {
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
                take.insert("case 0: return try Self._heldTake(.init(site: _turn.turn, action: "
                    + "SwiftTLA._boundAction(_turn, as: Self.Action.self)), on: &self, includeStutters: _includeStutters)", at: 0)
            } else {
                take.insert("case 0: return try Self._heldTake(_turn.turn, on: &self, includeStutters: _includeStutters)", at: 0)
            }
        }

        // Match the envelope once. Actions that call members must run on the whole holder.
        let actions = system.own?.actions ?? []
        guard !actions.isEmpty else { return (take, "return false") }
        let matches = actions.map { ".\(name(WiredSystemSyntax.inputCaseName($0)))(let _own)" }
        let apply = """
            switch _input {
            case \(matches.joined(separator: ", ")):
                guard _admitted || Self._admits(_own, on: self),
                      let _request = Self._stepInput(_own) else { return false }
                return SwiftTLA._stepInPlace {
                    _ = try self._performStep(_request)
                    return true
                } == true
            default: return false
            }
            """
        return (take, apply)
    }

    /// One scheduling site can have several bindings. Keep the concrete action
    /// that selected the process instance with its in-place call for replay.
    private static func wholeTurns(on owner: String, turns: [GeneratedMachineAPI.Action],
                                   hasTurnBindings: Bool) -> String {
        let inside = WiredSystemSyntax.insideCaseName(WiredSystemSyntax.ownRole)
        let type = "(@Sendable (Model) -> [SwiftTLA.SystemWholeTurn<\(systemSpecificationName)>])?"
        if hasTurnBindings {
            return """
                public static var _wholeTurns: \(type) { { _model in
                    \(owner)._boundTurns(on: _model).map { _turn in
                        (.init(site: _turn.site, action: .\(inside)(_turn.action)),
                         { @Sendable _value in try \(owner)._heldTake(_turn, on: &_value, includeStutters: false) })
                    }
                } }
                """
        }
        let entries = turns.enumerated().map { index, turn in
            let site = index + 1
            return "(.init(site: \(site), action: .\(inside)(.\(turn.swiftIdentifier))), "
                + "{ try \(owner)._heldTake(\(site), on: &$0, includeStutters: false) })"
        }
        return """
            public static var _wholeTurns: \(type) { { _ in
                [
                    \(entries.joined(separator: ",\n"))
                ]
            } }
            """
    }

    /// Settings affect identity. Only the owner's fields and each child's state under its role
    /// appear in the formal record. A member the composer cannot read is never composed
    /// (`_LinkWiring.owned`).
    static func ownedFormal(_ system: WiredSystemSyntax.System) -> String {
        let process = system.own?.checked.processes.first
        let formal = system.own?.checked.model
        var position = ""
        if let formal, let process {
            let field = formal.fields[process.position.index].name
            position = ", position: " + String(reflecting: field.tla ?? field.unescapedSwift)
        }
        let kept = SwiftEmitter.embeddedLocals(process).map { ", locals: " + $0 } ?? ""
        let members = system.members.filter { !$0.isLinked }.map { member in
            "SwiftTLA._LinkedFormal.owned(self.`\(member.handle)`, role: \(String(reflecting: member.handle)), in: &_formal)"
        }
        let own = system.own == nil ? "SwiftTLA.TLAValue.record(SwiftTLA.TLARecord([]))"
            : "SwiftTLA._LinkedFormal.record(try? SwiftTLA._heldFormal(Self.self, self)\(position)\(kept))"
        return """
            \(members.isEmpty ? "return " + own : "var _formal = " + own)
            \(members.joined(separator: "\n"))\(members.isEmpty ? "" : "\nreturn _formal")
            """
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
                cases.append("case 0: return .`\(name)`(SwiftTLA._boundAction(_turn, as: Self.Action.self))")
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
    static func ownedTurnsSource(_ system: WiredSystemSyntax.System, hasTurnBindings: Bool, generic: Bool) -> String {
        let first = system.own == nil ? 0 : 1
        let hasCopies = system.members.contains(where: \.isCopies)
        let own = system.own?.hasProcess == true
        var fixed = own ? ["for _turn in Self._heldTurns { _list.append(_Turn(number: _turn, box: 0, turn: _turn)) }"] : []
        var visits = own ? ["""
            for _turn in Self._heldTurns {
                try _visit(_Turn(number: _number, box: 0, turn: _turn))
                _number += 1
            }
            """] : []
        if hasTurnBindings {
            visits = ["""
                for _turn in Self._boundTurns(on: self) {
                    try _visit(_turn.owned(number: _number, box: 0))
                }
                _number += Self._heldTurns.count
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
            \(systemGeneric("_fixedTurns", "[_Turn]?", list, generic: generic))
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

    /// A typed input selects its own constants. Bound generated engines use the checked row
    /// directly. A file-local macro can instead reference the target gate's named scalars.
    package struct Capacity {
        let effects: OperationEffects?
        let receipt: (module: String, record: Gate.Record)?
        let links: [String]
        private let silent: Bool
        private let source: Syntax

        package init(
            effects: OperationEffects?, receipt: (module: String, record: Gate.Record)?,
            links: [String], outputs: Bool, source: some SyntaxProtocol
        ) {
            self.effects = effects
            self.receipt = receipt
            self.links = links
            self.silent = links.isEmpty && !outputs
            self.source = Syntax(source)
        }

        private static let missing = "SwiftTLA.LinkSlots.uncountable"

        private func missingDemand(_ operation: String, link: String?) -> SourceParseDiagnostic {
            let destination = link.map { "link '\($0)'" } ?? "outputs"
            return SourceParseDiagnostic(message: "Missing checked send count for \(operation) on \(destination). "
                + "Check the complete model with the SwiftTLAGate plugin.", source: source)
        }

        private func bound(_ operation: String, link: String?) throws -> String {
            if let effects {
                guard let row = effects.operations[operation], let count = row.demand(for: link) else {
                    throw missingDemand(operation, link: link)
                }
                return String(count)
            }
            guard let receipt else { throw missingDemand(operation, link: link) }
            let name = receipt.record.demandName(module: receipt.module, operation: operation, link: link)
            return "SwiftTLAGateRecord." + name
        }

        func gates(_ operation: String) throws -> String {
            let entries = try links.map { "\(String(reflecting: $0)): \(try bound(operation, link: $0))" }
            return "[" + entries.joined(separator: ", ") + "]"
        }

        /// The dispatch and the receipt use the same one-based owner turn.
        /// Different process sites can call the same authored method.
        func turnGates(_ site: Int) throws -> String {
            let entries = try links.map { link -> String in
                let value: String
                if let effects {
                    guard let row = effects.turns.first(where: { $0.key.roles.isEmpty && $0.key.number == site }),
                          let count = row.value.demand(for: link) else { throw missingDemand("turn \(site)", link: link) }
                    value = String(count)
                } else {
                    guard let receipt else { throw missingDemand("turn \(site)", link: link) }
                    let name = receipt.record.demandName(module: receipt.module, operation: nil, link: link)
                    value = "SwiftTLAGateRecord.\(name)(\(site))"
                }
                return "\(String(reflecting: link)): \(value)"
            }
            return "[" + entries.joined(separator: ", ") + "]"
        }

        /// The typed request selects the checked output count for both callers and mailbox admission.
        package func plan(_ operations: [String]) throws -> String {
            let cases = try operations.map { operation in
                "case .`\(operation)`: return .init(toHolder: \(try bound(operation, link: nil)))"
            }
            let body = cases.isEmpty ? "" : "switch input {\n" + cases.joined(separator: "\n") + "\n}"
            return "public static func plan(of input: StepInput) -> SwiftTLA.StepPlan {\n\(body)\n}"
        }

        package func input(_ operation: String) throws -> String {
            if silent { return "SwiftTLA.LinkSlots.none" }
            let values = try ([nil] + links.map(Optional.some)).map { try bound(operation, link: $0) }
            return "SwiftTLA.LinkSlots([\(values.joined(separator: ", "))])"
        }

        package func turn(_ site: String, owned: Bool) throws -> String {
            if silent { return "SwiftTLA.LinkSlots.none" }
            let values = try ([nil] + links.map(Optional.some)).map { link -> String in
                if let effects {
                    guard let body = effects.turnSelector(site: site, link: link, owned: owned) else {
                        throw missingDemand("a turn", link: link)
                    }
                    return "{ () -> Swift.Int in\n\(body)\n}()"
                }
                guard let receipt else { throw missingDemand("a turn", link: link) }
                let name = receipt.record.demandName(module: receipt.module, operation: nil, link: link)
                return "SwiftTLAGateRecord.\(name)(\(site))"
            }
            return "SwiftTLA.LinkSlots([\(values.joined(separator: ", "))])"
        }

        var unknown: String {
            "SwiftTLA.LinkSlots([" + Array(repeating: Self.missing, count: links.count + 1).joined(separator: ", ") + "])"
        }
    }

    /// One structural walk for every holder. A linked instance owns its state
    /// elsewhere in the composition. Only owned values are part of this key.
    package static func holderFields(_ type: String, read: [String], settings: [String], members: [String]) -> String {
        let own = settings.map { "try visitor.setting(left.`\($0)`, right.`\($0)`)" }
        let children = members.map { name in
            let field = ".`\(name)`"
            return "try visitor.setting(SwiftTLA._ownedIdentity(left\(field)), SwiftTLA._ownedIdentity(right\(field)))"
        }
        return """
            @_documentation(visibility: internal)
            public static func _heldFields<Visitor: SwiftTLA._HeldFieldVisitor>(
                _ left: \(type), _ right: \(type), into visitor: inout Visitor
            ) throws {
                \((read + own + children).joined(separator: "\n"))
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
            let ownChecked = own.checked
            if ownChecked.header?.hasNoLocalFairness == true { return [] }
            guard let formal = ownChecked.model else { return nil }
            let turns = ownChecked.turnActions
            guard turns.count == (compiled?.insideTurnActions.count ?? 0), own.hasProcess == !turns.isEmpty else { return nil }
            let inputs = Dictionary(uniqueKeysWithValues: own.actions.map { ($0, ".`\(WiredSystemSyntax.inputCaseName($0))`") })
            return fairnessConditions(of: formal, processes: own.hasProcess ? ownChecked.processes : [],
                                      turns: turns, inputs: inputs,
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
            return "if case .`\(action)` = _own { try _visit(Self._linkedInput(.`\(input)`(_own))) }"
        }
        let body = actions.isEmpty ? "" : """
            try Self._visitActionCandidates(model: .success(self)) { _own in
                \(cases.joined(separator: "\n"))
            }
            """
        return """
            @_documentation(visibility: internal)
            public func _visitLinkedInputs(_ _visit: (_Input) throws -> ()) throws {
                \(body)
            }
            """
    }

    /// The members of the one model protocol (`_LinkedModel`) on the author's struct of a model that holds only owned
    /// members (`WiredSystemSyntax.System.holdsOnlyOwned`): its inputs are the system's actions, its turns the system's
    /// inside steps, what it says is its own `@Outputs` enum. Each step runs on the value.
    /// A model with owned members sends its outputs to its holder on link 0.
    static func linkedModelSource(_ system: WiredSystemSyntax.System, host: StructDeclSyntax, own compiled: MacroCompilation?,
                                  hasTurnBindings: Bool, capacity: Capacity) throws -> String {
        guard system.holdsOnlyOwned else { return "" }
        let fairness = ownedHolderFairness(system, own: compiled)
        let cases = inPlaceStepSource(system, hasTurnBindings: hasTurnBindings)
        // Member declarations may live in other modules. Their generated facts
        // compose across that boundary without rerunning the gate or an action.
        let mayChoose = system.own?.chooses == true ? "true"
            : system.members.map { "\($0.typeName)._inputCanChoose" }.joined(separator: " || ")
        let says = saysOwnOutputs(system)
        // A purely owned holder with no output has no destination to reserve.
        let operations = system.own?.actions ?? []
        let sendCases: [String] = says ? operations.map { operation in
            let input = WiredSystemSyntax.inputCaseName(operation)
            return "if case .`\(input)`(let _own) = _input, let _request = Self._stepInput(_own) { "
                + "return SwiftTLA.LinkSlots([Self.plan(of: _request).toHolder]) }"
        } : []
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
            \(finishedHolder(system))
            @_documentation(visibility: internal)
            public typealias _Input = Machine.Action
            @_documentation(visibility: internal)
            public static var _inputCanChoose: SwiftTLA.TLAValue.BooleanLiteralType { \(mayChoose) }
            @_documentation(visibility: internal)
            \(systemGeneric("_holdsTurnState", nativeBoolType, storage.joined(separator: " && "), generic: host.genericParameterClause != nil))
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
                \(try capacity.turn("_turn", owned: true))
            }
            \(says ? try capacity.plan(operations) : "")
            @_documentation(visibility: internal)
            public static func _sends(_ _input: _Input) -> SwiftTLA.LinkSlots {
                \(sendCases.joined(separator: "\n"))
                return \(says ? capacity.unknown : "SwiftTLA.LinkSlots.none")
            }
            @_documentation(visibility: internal)
            public static func _port(_ _said: _Said) -> SwiftTLA.TLAValue.IntegerLiteralType { \(says ? "0" : "") }
            \(said)
            \(ownedTurnsSource(system, hasTurnBindings: hasTurnBindings, generic: host.genericParameterClause != nil))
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
    /// step can send on each link from its checked row.
    static func linkedHolderSource(_ system: WiredSystemSyntax.System, own compiled: MacroCompilation?, capacity: Capacity)
        throws -> String {
        guard system.holdsOnlyLinked, let own = system.own else { return "" }
        func name(_ identifier: String) -> String { "`" + identifier + "`" }
        // The links it holds, then the links its holder gives it (`requirements`), each a port in this order. Its owned
        // members live inside it: their turns are its turns, and their outputs go to its methods inside the same step.
        let links = system.members.filter(\.isLinked) + system.requirements
        let owned = system.members.filter { !$0.isLinked }
        let says = saysOwnOutputs(system)
        let unknown = capacity.unknown
        // The turns of its process that await an answer on a link: the call site is the turn's number in the plan.
        let plan = own.checked.processes.first?.plan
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
        for action in own.actions {
            let input = name(WiredSystemSyntax.inputCaseName(action))
            applies.append("case .\(input)(let _own): _sent = SwiftTLA._LinkedHolding.step(&self) { "
                + "try _SwiftTLASystem.perform(_own, on: &$0) }")
            sends.append("if case ._action(.\(input)) = _input { return \(try capacity.input(action)) }")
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
                    + "\(try capacity.input("$" + member.handle + ".outputs")) }")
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
                + "\(try capacity.input("$" + member.handle + ".outputs")) }")
            formals.append("case .\(role)(let _output): SwiftTLA._LinkedFormal.delivery(_output, from: \(type).self)")
            names.append("case .\(role): \(String(reflecting: handler.method))")
            wiring.append("""
                _wiring.link(_\(member.handle)._start, role: \(String(reflecting: member.handle)), capacity: \(member.capacity),
                             handler: \(String(reflecting: handler.method)), given: [\(given.isEmpty ? ":" : given.joined(separator: ", "))],
                             delivers: { _Input.\(role)($0) }, \(carries))
                """)
        }
        // The schedule preserves the one-based sites of the authored process.
        let turnMethods = (compiled?.insideTurnActions ?? []).map { compiled?.methods[$0.compiledAction]?.name }
        let hasTurns = own.hasProcess && !turnMethods.isEmpty
        // Each turn's name, as the export writes it: its `@Step` method's (as `ownTurnNames` names a holder's of owned members).
        let turnNames = turnMethods.indices.map { index -> String in
            let step = plan?.turns.indices.contains(index) == true ? plan?.turns[index] : nil
            let name = step.map { $0.method.tla ?? $0.name } ?? turnMethods[index] ?? "\(index + 1)"
            return "case \(index + 1): \(String(reflecting: name))"
        }
        // With owned members, a turn is the own process's or an owned member's (`ownedTurnMembers`).
        let ownedTurns = owned.isEmpty ? nil : try ownedTurnMembers(owned, system: system, hasTurns: hasTurns,
                                                                  capacity: capacity, turnNames: turnNames)
        if !awaits.isEmpty {
            // Validate and install only the continuation. Keep the actual doors,
            // queues and owned values on the same holder.
            inputCases.append("case _answer(SwiftTLA.TransitionEffectObservation, SwiftTLA.LinkedReturnAddress)")
            applies.append("""
                case ._answer(let _reply, let _address):
                    do { try Self._heldReceiving(_reply, address: _address, on: &self) }
                    catch { return false }
                    _sent = []
                """)
            sends.append("if case ._answer = _input { return SwiftTLA.LinkSlots.none }")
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
        let turnMembers = try ownedTurns ?? (hasTurns ? """
            @_documentation(visibility: internal)
            public typealias _Turn = SwiftTLA.TLAValue.IntegerLiteralType
            @_documentation(visibility: internal)
            public func _turns<_E: Error>(_ _visit: (_Turn) throws(_E) -> Void) throws(_E) {
                for _turn in Self._heldTurns { try _visit(_turn) }
            }
            @_documentation(visibility: internal)
            public static func _sends(_ _turn: _Turn) -> SwiftTLA.LinkSlots {
                \(try capacity.turn("_turn", owned: false))
            }
            @_documentation(visibility: internal)
            public mutating func _take(_ _turn: _Turn) -> SwiftTLA.TLAValue.BooleanLiteralType {
                let _sent = SwiftTLA._LinkedHolding.step(&self) {
                    guard try Self._heldTake(_turn, on: &$0) else { throw SwiftTLA._LinkedHolding.Declined() }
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
        let ownChecked = own.checked
        // Owner marks cover the next step, the process and the actions. Its
        // members write their own, and the composer promises each mailbox's delivery. Its turns are its process's steps
        // in `turnMethods` order; a holder whose turn the gate can't name writes none, so its claims stay undecided.
        let fairness: [String] = {
            guard !owned.contains(where: \.isCopies) else { return [] }
            let inputs = Dictionary(uniqueKeysWithValues: own.actions.map { action in
                (action, "._action(.\(name(WiredSystemSyntax.inputCaseName(action))))")
            })
            var marks: [String] = []
            if let header = ownChecked.header, let actions = header.inputFairness {
                if header.nextFairness != .none {
                    marks.append(".next(strong: \(header.nextFairness == .strong))")
                }
                for action in actions where action.fairness != .none {
                    guard let input = inputs[action.name.unescapedSwift] else { return [] }
                    marks.append(inputFairness(action.name.tla ?? action.name.unescapedSwift, action.fairness, input))
                }
            } else {
                let turns = ownChecked.turnActions
                guard let model = ownChecked.model, turns.count == turnMethods.count, hasTurns == !turns.isEmpty else { return [] }
                let processes = hasTurns ? ownChecked.processes : []
                guard !owned.isEmpty else { return linkedFairness(of: model, processes: processes, turns: turns, inputs: inputs) }
                guard let conditions = fairnessConditions(of: model, processes: processes, turns: turns, inputs: inputs, turnIs: {
                    "if case ._own(let _number) = _turn { [\($0)].contains(_number) } else { false }"
                }) else { return [] }
                marks = conditions
            }
            let members = owned.map { member in
                """
                SwiftTLA._LinkedFairness<Self>.mixed(\(member.typeName).self, named: \(String(reflecting: member.handle))) {
                    if case .\(name(member.handle))(let _inner) = $0 { _inner } else { nil }
                }
                """
            }
            return ["""
                public static var _linkedFairness: [SwiftTLA._LinkedFairness<Self>]? {
                    SwiftTLA._LinkedFairness.all([[\(marks.joined(separator: ",\n"))]\(members.map { ",\n" + $0 }.joined())])
                }
                """]
        }()
        return """
            \(finishedProcesses(positions: []))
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
                return \(unknown)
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
                \(owned.isEmpty ? "SwiftTLA._LinkedFormal.record(try? SwiftTLA._heldFormal(Self.self, self))" : ownedFormal(system))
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
        _ owned: [WiredSystemSyntax.System.Member], system: WiredSystemSyntax.System, hasTurns: Bool,
        capacity: Capacity, turnNames: [String]
    ) throws -> String {
        func name(_ identifier: String) -> String { "`" + identifier + "`" }
        var cases = hasTurns ? ["case _own(SwiftTLA.TLAValue.IntegerLiteralType)"] : []
        // A surrounding holder reserves against the whole role path. The local
        // process occupies box zero even when its enum case crosses a mixed boundary.
        var sites = hasTurns ? ["case ._own(let site): .init(number: site, box: 0, turn: site)"] : []
        var visits = hasTurns ? ["for _turn in Self._heldTurns { try _visit(._own(_turn)) }"] : []
        var takes = hasTurns ? ["""
            case ._own(let _turn):
                _sent = SwiftTLA._LinkedHolding.step(&self) {
                    guard try Self._heldTake(_turn, on: &$0) else { throw SwiftTLA._LinkedHolding.Declined() }
                }
            """] : []
        var names = hasTurns ? ["""
            case ._own(let _turn):
                switch _turn {
                \((turnNames + ["default: \"\\(_turn)\""]).joined(separator: "\n"))
                }
            """] : []
        for (offset, member) in owned.enumerated() {
            let role = name(member.handle), type = member.typeName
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
            let box = (system.own == nil ? 0 : 1) + offset
            sites.append("case .\(role)(let turn): turn._ownedPosition(box: \(box))")
            names.append("case .\(role)(let _turn): \"\(member.handle)_\" + SwiftTLA._memberTurnName(_turn, of: \(type).self)")
        }
        return """
            @_documentation(visibility: internal)
            public enum _Turn: Equatable, Sendable, SwiftTLA._OwnedTurnPath {
                \(cases.joined(separator: "\n"))

                public var _ownedSite: SwiftTLA._OwnedTurn? {
                    switch self {
                    \(sites.joined(separator: "\n"))
                    }
                }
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
                guard let _site = _turn._ownedSite else { return \(capacity.unknown) }
                return \(try capacity.turn("_site", owned: true))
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

extension Gate.Result.Binding {
    /// Apply checked specializations to Swift types. The receiver's concrete
    /// step witnesses survive an authored nested type shadowing a protocol alias.
    package func boundType(_ authored: TypeSyntax) throws -> String {
        let arguments = receivers.map(\.name) + payloads
        guard parameters.count == arguments.count else {
            throw SourceParseDiagnostic(message: "Supply each concrete argument of the holder.", source: declaration.name)
        }
        let substitutions = Dictionary(uniqueKeysWithValues: zip(parameters, arguments.map { TypeSyntax(stringLiteral: $0) }))
        let formal = Set(parameters.prefix(receivers.count))
        let specialized = ConcreteRecordArguments(substitutions, modelParameters: formal)
        return specialized.rewrite(authored).trimmedDescription
    }
}

/// Ordinary systems and checked specializations lift the same typed operation
/// table. Box routing is decided once, before the generated Swift is compiled.
struct WiredActionSurface {
    var actionCases: [String] = []
    var descriptions: [String] = []
    private var entries: [String] = []
    private var insideActions: [String] = []

    mutating func inside(_ handle: String, machine: String, index position: Int?, copies: Bool = false) {
        let inside = WiredSystemSyntax.insideCaseName(handle)
        if copies {
            actionCases.append("case \(escaped(inside))(SwiftTLA.MemberID<\(machine).SystemModel>, \(machine).Action)")
            descriptions.append("case .\(escaped(inside))(let id, let action): \"\(inside)[\\(id)](\\(action))\"")
        } else {
            actionCases.append("case \(escaped(inside))(\(machine).Action)")
            descriptions.append("case .\(escaped(inside))(let action): \"\(inside)(\\(action))\"")
        }
        guard let position else { return }
        let copy = copies ? "_, " : ""
        insideActions.append("if case .\(inside)(\(copy)let value) = action { return (\(position), value) }")
    }

    @discardableResult
    mutating func input(
        _ member: String, operation: String, as visible: String, ownArguments: Bool? = nil
    ) -> (entry: String, input: String, unwrap: String) {
        let input = WiredSystemSyntax.inputCaseName(visible)
        let entry = "\(member).SystemActions().\(escaped(operation))"
        let unwrap = "{ if case .\(escaped(input))(let action) = $0 { action } else { nil } }"
        let publicName = escaped(visible)
        actionCases.append("case \(escaped(input))(\(member).Action)")
        descriptions.append("""
        case .\(escaped(input))(let action): SwiftTLA._systemPassthroughDescription(\(String(reflecting: visible)), action)
        """)
        if let ownArguments {
            let result = ownArguments ? "\(member)._SystemCall_\(operation)<Action>" : "Action"
            actionCases.append("public static var \(publicName): \(result) { SystemActions().\(publicName)._value }")
            entries.append("public let \(publicName) = \(entry)._lifted(Action.\(escaped(input)), \(unwrap))")
            if ownArguments { entries.append("public static var \(publicName): Self { Self() }") }
            return (entry, input, unwrap)
        }
        actionCases.append("public static let \(publicName) = SystemActions().\(publicName)._value")
        entries.append("""
        public let \(publicName) = \(entry)._lifted(Action.\(escaped(input)), \(unwrap))
        public static let \(publicName) = SwiftTLA._systemActionName(Self(), \(entry))
        """)
        return (entry, input, unwrap)
    }

    private func escaped(_ name: String) -> String { "`" + name + "`" }

    func source(propertyCases: [String], ownProperties: [String], extraProperties: String) -> String {
        """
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
                [\(ownProperties.map { ".`\($0)`" }.joined(separator: ", "))] + \(extraProperties)
            }
        }

        public static func _insideAction(_ action: Action) -> (SwiftTLA.TLAValue.IntegerLiteralType, any Swift.Hashable & Swift.Sendable)? {
            \(insideActions.joined(separator: "\n"))
            return nil
        }
        """
    }
}
