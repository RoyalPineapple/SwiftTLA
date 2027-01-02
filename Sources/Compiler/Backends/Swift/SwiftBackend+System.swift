import enum SwiftTLACheckedModel.LinkedWire
import enum SwiftTLAGateCore.Gate
import struct SwiftTLACheckedModel.OperationEffects
import struct SwiftTLACheckedModel.Model
import struct SwiftTLACheckedModel.Name
import enum SwiftTLACheckedModel.Stmt
import struct SwiftTLAExport.FormalNames
import SwiftSyntax
import SwiftTLA
import SwiftTLACompilerSupport

/// The members `@TLAModel` writes in a model with members: the specification that `SystemSnapshot` runs.
///
/// The model's own syntax gives the roles, the `@Outputs` methods and the claims. Everything a member declares is named
/// through the member's checked subject (its actions, effects and properties), so Swift
/// resolves it wherever the member is declared. Nothing here reads a member's declaration.
///
/// A holder used as a member declares its own typed outputs to its parent.
///
/// The holder's inputs and process sites are typed operations on the same struct that owns its members.
/// Only real children need member storage. The scheduler retains the formal role and site of each turn.
extension SwiftBackend {
    /// The name of the system's checked machine.
    /// The name of the generated specification type.
    static let systemSpecificationName = "_SwiftTLASystem"
    package typealias SystemSites = (handlers: [String: String], invariants: [String: String])
    /// The generated members of `system`, the model `typeName`. `own` is the compiled own part, when it has one: its
    /// members are emitted next to the system's.
    package static func systemMembers(
        _ system: WiredSystemSyntax.System, host: StructDeclSyntax, model: Model?, effects: OperationEffects?,
        receipt: (module: String, record: Gate.Record)?, own: MacroCompilation?, sites: SystemSites
    ) throws -> [DeclSyntax] {
        try AuthoredSwiftSource.withCompilerStack {
            try emitSystemMembers(system, host: host, model: model, effects: effects, receipt: receipt, own: own, sites: sites)
        }
    }

    private static func emitSystemMembers(
        _ system: WiredSystemSyntax.System, host: StructDeclSyntax, model: Model?, effects: OperationEffects?,
        receipt: (module: String, record: Gate.Record)?, own: MacroCompilation?, sites: SystemSites
    ) throws -> [DeclSyntax] {
        let links = system.members.filter(\.isLinked) + system.requirements
        let capacity = Capacity(effects: effects, receipt: receipt, links: links.map(\.handle),
                                outputs: saysOwnOutputs(system), source: host.name,
                                holds: system.members.contains { !$0.isLinked && !$0.isCopies })
        if (!system.enabledMembers.isEmpty || system.needsEnabledReceipt) && !system.holdsOnlyOwned {
            throw SourceParseDiagnostic(message: "A selected member turn needs an entirely owned holder.", source: host.name)
        }
        let ownerQueries = own.map { system.queriesOwner || !$0.enabledSteps.isEmpty } ?? false
        if ownerQueries && !system.holdsOnlyOwned {
            throw SourceParseDiagnostic(message: "isEnabled on the owner needs an entirely owned model.", source: host.name)
        }
        let queries = try SystemQueries(system, host: host, model: model, own: own)
        let calls = system.own?.calledOperations ?? [:]
        // Use the same authored processes as the held turn's parameter type.
        let hasTurnBindings = own.map { SwiftEmitter(model: $0).hasTurnBindings } ?? false
        let memberSettings = try settingsForRoles(system, receipt: receipt)
        let source = try (ownerQueries ? ownerEnabledness(own, targetBinding: system.targetBinding) : "")
            + heldSteps(system, receipt: receipt, host: host)
            + systemSource(system, memberSettings: memberSettings, declaration: host, sites: sites, queries: queries, calls: calls,
                                compiled: own, hasTurnBindings: hasTurnBindings, capacity: capacity)
            + ownedFormal(system) + finishedHolder(system) + "\n"
            + linkedModelSource(system, host: host, own: own, hasTurnBindings: hasTurnBindings, capacity: capacity)
        guard let own else {
            let surface = SwiftEmitter.noInputReceiver(action: "_SwiftTLASystem.Action") + "\n"
            let fields = holderFields("Self", read: [], settings: system.configuration.map(\.name),
                                      members: system.members.filter { !$0.isLinked }.map(\.handle))
            return try nativeDeclarations(surface + source + "\n" + fields + "\n" + SwiftEmitter.noCopyFamily)
        }
        let emitter = SwiftEmitter(model: own, ownerQueries: ownerQueries)
        var declarations = try emitter.ownerDeclarations(for: system)
        declarations += try emitter.ownedInitialDeclarations(for: system, memberSettings: memberSettings)
        declarations += try emitter.ownerTurnDeclarations()
        return declarations + (try nativeDeclarations(source))
    }

    /// Match only the holder's own inputs and turns. Unprojected movement
    /// stays nil so the checker tests the entire composed transition.
    private static func ownerFairnessSource(_ system: WiredSystemSyntax.System, compiled: MacroCompilation?) -> String {
        guard let compiled, compiled.promisesFairness else { return "" }
        return """
            @_documentation(visibility: internal)
            public static func _ownerFairness(_ configuration: Configuration) throws
                -> [SwiftTLA.MachineFairnessCondition<SwiftTLA.SystemSnapshot<Self>, Action>] {
                try Model._ownerConditions(configuration: configuration).map { condition
                    -> SwiftTLA.MachineFairnessCondition<SwiftTLA.SystemSnapshot<Self>, Action> in
                    let matches = condition.matches
                    let changes = condition.changes.map { projected
                        -> @Sendable (SwiftTLA.SystemSnapshot<Self>, SwiftTLA.SystemSnapshot<Self>) throws -> \(nativeBoolType) in
                        { before, after in
                            try projected(before._systemModelForStep(), after._systemModelForStep())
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
    private static func ownerEnabledness(_ own: MacroCompilation?, targetBinding: Bool) -> String {
        guard let own else { return "" }
        let inside = WiredSystemSyntax.insideCaseName(WiredSystemSyntax.ownRole)
        var cases: [String] = []
        let inputs = own.inputActions.map { ".\($0.action.swiftIdentifier)" }
        if !inputs.isEmpty {
            let select = SwiftEmitter(model: own).usesActionAsStepInput ? "_selected = ._input(_action)" : """
                guard let input = Self._stepInput(_action) else { return false }
                _selected = ._input(input)
                """
            cases.append("case " + inputs.joined(separator: ", ") + ":\n" + select)
        }
        for site in own.insideTurnActions {
            cases.append("case .\(site.swiftIdentifier): _selected = .`\(inside)`(_action)")
        }
        if inputs.count + own.insideTurnActions.count != own.api.actions.count {
            cases.append("default: return false")
        }
        return """
            \(StructModelSyntax.enablednessDeclarations(targetBinding: targetBinding, holder: true))
            fileprivate static func _swiftTLAEnabled(_ _action: Action, on _model: Self,
                                                     query: SwiftTLA._AuthoredCursor.Query) throws -> SwiftTLA.TLAValue.BooleanLiteralType {
                let _selected: _SwiftTLASystem.Action
                switch _action {
                \(cases.joined(separator: "\n"))
                }
                return try SwiftTLA.SystemSnapshot<_SwiftTLASystem>._ownedEnabled(_selected, on: _model, query: query)
            }

            """
    }

    /// One overload for the selected owned turns. The checked role path constructs
    /// the real machine case. It adds neither a StepInput nor a public operation.
    private static func heldSteps(
        _ system: WiredSystemSyntax.System, receipt: (module: String, record: Gate.Record)?, host: StructDeclSyntax
    ) throws -> String {
        let access = system.targetBinding ? "" : "private "
        let operation: String
        if system.needsEnabledReceipt {
            guard let receipt else {
                throw SourceParseDiagnostic(message: "Selecting a sibling's turn requires SwiftTLAGate in this target.", source: host.name)
            }
            operation = access + "typealias _OwnedOperation = " + receipt.record.enabledName(module: receipt.module)
        } else {
            guard !system.enabledMembers.isEmpty else { return "" }
            operation = access + Gate.EnabledSite.selector(system.enabledMembers, named: "_OwnedOperation", action: "_SwiftTLASystem.Action")
        }
        return """
            \(operation)
            \(access)enum _OwnedSelection: Swift.Sendable { case action(_OwnedOperation) }

            \(access)func isEnabled(_ _probe: _OwnedSelection, _swiftTLAChoices: SwiftTLA.ChoiceScript? = nil,
                                    _swiftTLAAssertions: SwiftTLA._AuthoredAssertions? = nil) -> SwiftTLA.TLAValue.BooleanLiteralType {
                let _selected: _SwiftTLASystem.Action
                switch _probe {
                case .action(let _operation): _selected = _operation.selected
                }
                let query = SwiftTLA._AuthoredCursor.Query.authored(choices: _swiftTLAChoices, assertions: _swiftTLAAssertions)
                return query.answer { try SwiftTLA.SystemSnapshot<_SwiftTLASystem>._ownedEnabled(_selected, on: self, query: query) }
            }

            """
    }

    private static func networkStart(_ system: WiredSystemSyntax.System) -> String {
        let receives = system.own?.checked.processes.first?.plan?.turns.contains { $0.call != nil } == true
        let delivery = receives ? """
            public static func _receive(_ response: any Swift.Sendable,
                address: SwiftTLA.LinkedReturnAddress, on _model: inout Model) throws {
                try Model._heldReceiving(response, address: address, on: &_model)
            }
            """ : ""
        return """
            public static func _networkRoots(_ _parts: SwiftTLA.SystemModels) throws -> [Model] {
                try Model._networkRoots(_parts)
            }
            public static func _recordedRoot(_ _parts: SwiftTLA.SystemModels, selecting _saved: SwiftTLA.TLAStateProjection) throws -> Model? {
                let roots = try Model._networkRoots(_parts, restoring: _saved)
                return roots.count == 1 ? roots.first : nil
            }
            \(delivery)
            """
    }

    /// Swift needs the typed accessors in the defining module even when
    /// checking must wait for the consumer's declaration record.
    package static func ownedAccessors(_ system: WiredSystemSyntax.System, sites: [String: String]) throws -> [DeclSyntax] {
        try nativeDeclarations(lexicalAccessors(system, sites: sites))
    }

    private static func lexicalAccessors(_ system: WiredSystemSyntax.System, sites: [String: String]) throws -> String {
        // Reads of both endpoints can call private helpers. Keep those bodies and fixed
        // domains on the declaration, even when the binding lives in another file.
        let access = system.targetBinding ? "" : "private "
        let claims = try system.claims.enumerated().compactMap { index, claim -> String? in
            switch claim.kind {
            case .move:
                guard let body = claim.declaration.bindings.first?.accessorBlock?.getterBody else {
                    throw SourceParseDiagnostic(message: "A move invariant needs a getter.", source: claim.declaration)
                }
                return PreviousReads.method(claim.name, body: body, reads: system.reads, access: access)
            case .temporal:
                return claim.observation?.move?.declaration("_swiftTLAMove\(index)", parameters: [], access: access)
            case .perId(_, let key, let ids):
                let values = ids?.trimmedDescription ?? "\(key.trimmedDescription).allCases"
                return """
                \(access)func _swiftTLAClaimIds_\(claim.name)() -> [\(key.trimmedDescription)] {
                    Swift.Array(\(values))
                }
                """
            default: return nil
            }
        }
        func escaped(_ name: String) -> String { "`" + name + "`" }
        // The `_modify` accessor of an `@Owned` member's property calls this method right after a call into the member
        // returns: the model's `@Outputs` method takes each output of the call, in order, before the caller's next line.
        // The accessor cannot throw: an error of the method fails the step once the author's method returns.
        let handlers = system.members.filter { !$0.isLinked }.map { member in
            if member.isCopies {
                return copiesTakes(member, handler: system.handlers.first { $0.memberHandle == member.handle },
                                   location: sites[member.handle])
            }
            guard let handler = system.handlers.first(where: { $0.memberHandle == member.handle }) else {
                return """
                private mutating func _swiftTLATakeOutputs_\(member.handle)(
                    choices _choices: SwiftTLA.ChoiceScript?, assertions _assertions: SwiftTLA._AuthoredAssertions?
                ) {
                    SwiftTLA._dropOwnedOutputs(&self._\(member.handle))
                }
                """
            }
            // What the member said is on the member, typed: each goes to the author's method as it is.
            let outbox = "self._\(member.handle)._swiftTLAOutputs"
            let take = """
                _assertions?.consumed(_output, of: \(outbox), from: \(String(reflecting: member.handle)),
                    handler: \(String(reflecting: handler.method)), location: \(sites[member.handle] ?? "nil"))
                do {
                    try SwiftTLA._authoredStep(\(escaped(handler.method))(_output, _swiftTLAChoices: _choices, _swiftTLAAssertions: _assertions))
                } catch {
                    SwiftTLA._failOwnedOutputs(error, in: &_swiftTLARequests)
                    return
                }
                """
            return """
            // One output, the common case, comes off the end of the outbox, which keeps its buffer. More are moved
            // out, not copied, so emptying them allocates nothing, and their buffer goes back to the member for its
            // next step unless the method made the member say more.
            private mutating func _swiftTLATakeOutputs_\(member.handle)(
                    choices _choices: SwiftTLA.ChoiceScript?, assertions _assertions: SwiftTLA._AuthoredAssertions?
                ) {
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
        }
        return (claims + handlers).joined(separator: "\n")
    }

    /// `memberSettings` names, for each field that holds a member's configuration, that member's settings in the order
    /// its initializer takes them, each with its type.
    private static func configurationSource(
        _ fields: [WiredSystemSyntax.System.ConfigurationField],
        formal: [(name: String, path: [String])], nested: [String] = [], empty: Set<String> = [],
        memberSettings: [String: [(name: String, type: String)]] = [:]
    ) -> String {
        func name(_ key: String) -> String { "`" + key + "`" }
        let inputs = fields.map { "\(name($0.name)): \($0.type)" + (empty.contains($0.name) ? " = .init()" : "") }
        let parameters = formal.map { field in
            "SwiftTLA._systemParameter(\(String(reflecting: field.name)), self." + field.path.map(name).joined(separator: ".") + ")"
        }
        // Each setting read back from its formal value, then the fields built from them as `init` takes them.
        let formalName = Dictionary(formal.map { ($0.path, $0.name) }, uniquingKeysWith: { first, _ in first })
        var reads: [String] = []
        func read(_ path: [String], as type: String) -> String {
            let local = "_read\(reads.count)"
            let spelled = formalName[path].map { String(reflecting: $0) } ?? "nil"
            reads.append("guard let \(local) = SwiftTLA._restoredSetting(projection, \(spelled), as: (\(type)).self) else { return nil }")
            return local
        }
        let restoredArguments = fields.map { field -> String in
            guard let settings = memberSettings[field.name] else { return "\(name(field.name)): \(read([field.name], as: field.type))" }
            let inner = settings.map { "\($0.name): \(read([field.name, $0.name], as: $0.type))" }
            return "\(name(field.name)): .init(\(inner.joined(separator: ", ")))"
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
                public static func _restored(from projection: SwiftTLA.TLAStateProjection) throws -> Self? {
                    \(reads.joined(separator: "\n"))
                    return try SwiftTLA._restoredConfiguration(Self(\(restoredArguments.joined(separator: ", "))))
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
        var memberSettings: [String: [(name: String, type: String)]] = [:]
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
                type = child.settings.isEmpty ? "SwiftTLA.EmptyModelConfiguration" : child.type + ".Configuration"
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
            memberSettings[role] = try child.settings.map { (name: $0.name, type: try binding.boundType($0.type)) }
            fields.append(.init(name: role, type: type))
            let inputs = child.settings.map { setting in
                paths.insert([role, setting.name])
                return "\(setting.name): model.\(name(role)).\(name(setting.name))"
            }
            projection.append("\(role): .init(\(inputs.joined(separator: ", ")))")
        }
        let formalNames = try FormalNames(model)
        let formal = model.settings.enumerated().map { index, setting in
            (name: formalNames.settings[index].text, path: binding.settingPaths[index] ?? [setting.name.unescapedSwift])
        }
        guard Set(formal.map(\.path)) == paths, formal.count == paths.count,
              binding.suppliedRoles.keys.allSatisfy({ role in fields.contains { $0.name == role } }) else {
            throw SourceParseDiagnostic(message: "Every checked setting needs its own typed configuration path.", source: authored.name)
        }
        if formal.isEmpty {
            return ("public typealias Configuration = SwiftTLA.EmptyModelConfiguration", "")
        }
        let source = configurationSource(fields, formal: formal, nested: groups, empty: empty, memberSettings: memberSettings)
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
            if arguments.contains(where: { $0.value.needsProjection }) {
                guard let receipt else {
                    throw SourceParseDiagnostic(message: "Building '\(member.handle)' needs its bound settings.", source: member.site)
                }
                let field = receipt.record.settingName(module: receipt.module, member: member.handle)
                settings[member.handle] = "try \(field)(_configuration)"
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
        _ system: WiredSystemSyntax.System, memberSettings: [String: String],
        ownerStart: ((select: String, arguments: [String])) throws -> String? = { _ in nil }
    ) throws -> String {
        let configuration = system.configuration.isEmpty ? "SwiftTLA.EmptyModelConfiguration" : "Configuration"
        // A linked product has already selected the real child occurrences.
        // Consume them at the same authored initialization sites as owned choices.
        let reads = system.members.enumerated().map { index, member in
            let read = member.isCopies ? (member.isLinked ? "_linkedCopies" : "copies") : "model"
            return "_\(member.handle): try _parts.\(read)(\(index), as: \(member.typeName)._checkerSubject)"
        }
        let settings = system.configuration.isEmpty ? ".init()" : "try _parts._configuration(as: Configuration.self)"
        let selected = reads.isEmpty ? "" : "guard let _members = try _select(_choices) else { continue }"
        let arguments = reads.isEmpty ? [] : ["_swiftTLAMembers: _members"]
        let start: String
        if let initial = try ownerStart((selected, arguments)) {
            start = initial
        } else {
            let inputs = arguments + system.startParameters.map { "\($0): _configuration.`\($0)`" }
            start = """
            \(selected)
            result.append(Self(\(inputs.joined(separator: ", "))))
            """
        }
        // A required link is provided by the surrounding network and has no
        // child value of its own to select or pass into the initializer.
        let load = reads.isEmpty ? "" : "let _members = _SwiftTLAInitialMembers(\(reads.joined(separator: ", ")))"
        let selectionArgument = reads.isEmpty ? "" : " { _ in _members }"
        let selector = reads.isEmpty ? "" : ", selecting _select: (SwiftTLA._InitialChoices) throws -> _SwiftTLAInitialMembers?"
        let construction = """
            fileprivate static func _networkRoots(_ _parts: SwiftTLA.SystemModels,
                restoring _saved: SwiftTLA.TLAStateProjection? = nil) throws -> [Self] {
                \(load)
                return try _holderStarts(configuration: \(settings), restoring: _saved)\(selectionArgument)
            }

            private static func _holderStarts(configuration _configuration: \(configuration),
                restoring _saved: SwiftTLA.TLAStateProjection? = nil\(selector)) throws -> [Self] {
                var result: [Self] = []
                let _choices = SwiftTLA._InitialChoices(checking: _saved == nil)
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
                domains.append("try \(member.typeName)._checkerSubject._requireOwnedCopyStart(role: \(String(reflecting: member.handle)))")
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

    private static func performSource(_ compiled: MacroCompilation?) -> String {
        guard let compiled, !compiled.inputActions.isEmpty else {
            return "throw SwiftTLA.ModelCompositionError.unsupportedInput(Model.self, _action)"
        }
        let emitter = SwiftEmitter(model: compiled)
        let returns = compiled.inputActions.contains { emitter.returnsValue($0.method.name) }
        let step = "_model._performStep(_request, choices: _choices, assertions: _assertions)"
        let result = returns ? "return try \(step)._observation(matching: nil, recording: true)"
            : "_ = try \(step)\nreturn nil"
        return """
            guard case ._input(let _request) = _action else { throw SwiftTLA.ModelCompositionError.unsupportedInput(Model.self, _action) }
            \(result)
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
                handler: \(reply), dropped: [\(dropped)], capacity: \(member.widths.inbox),
                outboxCapacity: \(member.widths.outbox), returns: \(returns),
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

    private static let noOwnerInputs = """
        public static func _visitOwnerInputs(_: Model, pools _: SwiftTLA.MemberIDPools, _: (Action) throws -> Void) throws {}
        public static func _isInput(_: Action) -> Swift.Bool { false }
        public static func _acceptsArguments(_: Action, on _: Model, refusals _: SwiftTLA.RefusalReasons?) -> Swift.Bool { false }
        """

    /// The root value already stores its state, control and outputs. Bind its typed
    /// cases here without registering another executable member for the same value.
    private static func directOwnerSource(_ system: WiredSystemSyntax.System, compiled: MacroCompilation,
                                          actionCount: Int) throws -> String {
        let emitter = SwiftEmitter(model: compiled)
        var cases: [String] = []
        let inputs = try compiled.inputActions.map { api, method in
            let formal = try compiled.formalName(of: api)
            return "\(String(reflecting: formal)): \(String(reflecting: method.name))"
        }
        let lift = emitter.usesActionAsStepInput ? "" : "._ownerAction"
        if !inputs.isEmpty {
            cases.append("case ._input(let value): return value\(lift)")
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
        let fields = (system.own?.stateNames ?? []).sorted().map {
            "(name: \(String(reflecting: $0)), value: SwiftTLA._reportValue(_model.`\($0)`))"
        }.joined(separator: ", ")
        let location = compiled.surface.actionLocations.isEmpty ? "" : """
            public static func _ownerLocation(_ name: String) -> SwiftTLA.AuthoredBranchLocation? {
                Model._actionLocations[name]
            }
            """
        let reply = compiled.inputActions.contains { emitter.returnsValue($0.method.name) } ? """
            public static func _ownerReplies(_ action: OwnAction) -> \(nativeBoolType) { Model._hasReply(action) }
            """ : ""
        let call = cases.isEmpty ? "" : """
            public static func _ownAction(_ action: Action) -> OwnAction? {
                switch action {
                \(cases.joined(separator: "\n"))
                \(cases.count < actionCount ? "default: return nil" : "")
                }
            }
            public static func _recordedOwnerAction(_ call: SwiftTLA.FormalActionCall, pools: SwiftTLA.MemberIDPools) throws -> Action? {
                try Model._recordedOwnerAction(call, pools: pools)
            }
            public static func _ownerCall(_ action: OwnAction) throws -> SwiftTLA.FormalActionCall {
                try Model._formalCall(for: action)
            }
            public static func _ownerLabels(_ action: OwnAction) -> [String] {
                Model._systemFormalLabels(for: action)
            }
            """
        let external = compiled.inputActions.filter { input in
            compiled.surface.authoredStruct?.actions[input.method.name]?.sentByHolder.isEmpty != false
        }
        let accepts: String
        if external.isEmpty {
            accepts = "return false"
        } else {
            let check = "return Model._admits(input, on: model, refusals: _refusals)"
            let names = external.map { ".\($0.action.swiftIdentifier)" }.joined(separator: ", ")
            let all = external.count == inputs.count
            let match = all ? check : "switch input { case \(names): \(check); default: return false }"
            accepts = """
                switch action {
                case ._input(let input): \(match)
                \(actionCount > 1 ? "default: return false" : "")
                }
                """
        }
        let visit = inputs.isEmpty ? noOwnerInputs : """
            public static func _visitOwnerInputs(_ model: Model, pools: SwiftTLA.MemberIDPools, _ _visit: (Action) throws -> Void) throws {
                try Model._visitActionCandidates(model: model, pools: pools) { try _visit(._input($0)) }
            }
            public static func _isInput(_ action: Action) -> Swift.Bool {
                \(actionCount > 1 ? "guard case ._input = action else { return false }" : "")
                return true
            }
            public static func _acceptsArguments(_ action: Action, on model: Model, refusals _refusals: SwiftTLA.RefusalReasons?) -> Swift.Bool {
                \(accepts)
            }
            """
        let positions = system.own.map { Gate.NativeStorage($0.declaration, checked: $0.checked).positions } ?? []
        let turnCount = system.own?.processes.reduce(0) { $0 + ($1.plan?.turns.count ?? 0) } ?? 0
        let finished = positions.map { position in
            position.family != nil ? "model.\(position.storage).values.allSatisfy { $0 == .finished }"
                : "model.\(position.storage) == .finished"
        }.joined(separator: " && ")
        let completion = positions.isEmpty ? "" : """
            public static func _ownerFinished(_ model: Model) -> \(nativeBoolType) { \(finished) }
            """
        return """
            \(visit)
            \(completion)
            public static var _ownerInputs: [String: String] { [\(inputs.isEmpty ? ":" : inputs.joined(separator: ", "))] }
            public static var _ownerTurnCount: Int { \(turnCount) }
            public static var _ownerChecksDeadlock: \(nativeBoolType) { \(system.own?.checksDeadlock ?? true) }
            \(call)
            \(location)
            \(reply)
            \(emitter.embeddedPositionDeclaration(named: "_ownerPosition"))
            \(emitter.embeddedLocalDeclaration(named: "_ownerLocals"))
            public static func _ownerFields(_ _model: Model) -> [(name: String, value: String)] {
                [\(fields)]
            }
            public static func _ownerProjection(_ _model: Model, exported: \(nativeBoolType)) throws -> SwiftTLA.TLAStateProjection {
                try SwiftTLA._heldFormal(Model.self, _model, omittingHolderOutputs: exported)
            }
            """
    }

    private static func systemSource(_ system: WiredSystemSyntax.System, memberSettings: [String: String],
                                     declaration: StructDeclSyntax,
                                     sites: SystemSites, queries: SystemQueries, calls: [String: Set<String>],
                                     compiled: MacroCompilation?,
                                     hasTurnBindings: Bool, capacity: Capacity) throws -> String {
        let host = declaration.name
        let typeName = host.text
        let specification = systemSpecificationName
        func name(_ identifier: String) -> String { "`" + identifier + "`" }
        // Generated code reaches a member through its storage, `_name`: a `@Linked` member's property locks its getter,
        // and an `@Owned` member's property hands the outputs of a call to the model's `@Outputs` method.
        func storage(_ handle: String) -> String { system.storage(handle) }
        // The boxes: the own part first, then the members, each with the machine that a step of the box runs.
        let ownRole = WiredSystemSyntax.ownRole
        let boxes = system.members.map { (handle: $0.handle, machine: "SwiftTLA._CheckedSubject<\($0.typeName)>") }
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
            let member = system.targetBinding ? "$0" : "_model[_swiftTLAChild_\(handler.memberHandle): _choices, assertions: _assertions]"
            let install = many ? """
                guard \(member)[_id] != nil else {
                    throw SwiftTLA.ModelCompositionError.missingCopy(role: \(String(reflecting: handler.memberHandle)), id: _id.description)
                }
                \(member)[_id]!._swiftTLAOutputs._said = _batch
                """ : "\(member)._swiftTLAOutputs._said = _batch"
            let write = system.targetBinding ? """
                \(many ? "try " : "")_model._swiftTLAWith_\(handler.memberHandle)(choices: _choices, assertions: _assertions) {
                    \(install)
                }
                """ : install
            return """
            SwiftTLA.SystemHandler(\(source): \(try position(handler.memberHandle)), \(sender).self,
                dropping: [\(handler.dropped.map { String(reflecting: $0) }.joined(separator: ", "))],
                install: { _model, _batch\(many ? ", _id" : ""), _choices, _assertions in
                    \(write)
                })
            """
        }
        let links = system.members.filter(\.isLinked)
        let outputs = inFlightHandlers(system)
        let outboxes = outputs.map { "$" + $0.memberHandle }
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
                    SwiftTLA.SystemLink._operations(\(role.typeName)._checkerSubject,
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
                guard let (index, handler) = outputs.enumerated().first(where: { $0.element.memberHandle == handle }) else {
                    throw SourceParseDiagnostic(message: "No output handler for '\(handle)'.", source: member.site)
                }
                try addWire(wire, delivery) { box in
                    """
                    SwiftTLA.SystemWire(from: \(box), receiver: \(member.typeName).self,
                        method: \(String(reflecting: handler.method)), location: \(sites.handlers[handler.memberHandle] ?? "nil"),
                        handler: { _model, _output, _choices, _assertions in
                            try SwiftTLA._authoredStep(_model.\(name(system.handlerCall(handler.method)))(_output\(many ? ", from: _id" : ""),
                                _swiftTLAChoices: _choices, _swiftTLAAssertions: _assertions))
                        },
                        dropping: [\(handler.dropped.map { "\(member.typeName)._Outputs._case_\($0)" }.joined(separator: ", "))],
                        capacity: \(member.widths.outbox), delivery: .\(name(delivery))\(many ? "(_id)" : ""),
                        outputPort: \(capacity.links.count + 1 + index))
                    """
                }
            case .input:
                guard let port = links.firstIndex(where: { $0.handle == handle }) else {
                    throw SourceParseDiagnostic(message: "Missing input port for '\(handle)'.", source: member.site)
                }
                let receive = SystemFormalNames.deliveryStepName(from: ownRole, effect: "_send_" + handle)
                try addWire(wire, receive) { box in
                    """
                    SwiftTLA.SystemWire(sendingTo: \(box), \(member.typeName)._checkerSubject, from: \(parent),
                        role: \(String(reflecting: handle)), port: \(port + 1), capacity: \(member.widths.inbox),
                        \(many ? "copy: _id, " : "")delivery: .\(name(receive))\(many ? "(_id)" : ""),
                        receiver: \(member.typeName).self,
                        input: \(member.typeName)._stepInput,
                        operation: \(member.typeName)._deliveryOperation)
                    """
                }
            case .reply:
                try addWire(wire, delivery, condition: "_awaits_\(handle)") { box in
                    """
                    SwiftTLA.SystemWire<\(specification)>(
                        returningFrom: \(box), capacity: \(member.widths.outbox), delivery: .\(name(delivery)),
                        receiver: \(member.typeName).self)
                    """
                }
            }
        }
        // A linked member's output runs the receiver's checked handler in the same step.
        let sendsOnLinks = !capacity.links.isEmpty || capacity.hasNested
        let turns = compiled?.insideTurnActions ?? []
        var sendBounds: [String] = []
        for action in sendsOnLinks ? system.own?.actions ?? [] : [] {
            sendBounds.append("if case ._input(.\(name(action))) = _action { "
                + "return \(try capacity.input(action)) }")
        }
        // An owned member's output handler can send on a link from an own turn. Even a quiet branch waits for room.
        if sendsOnLinks, !turns.isEmpty {
            let inside = name(WiredSystemSyntax.insideCaseName(ownRole))
            for (offset, turn) in turns.enumerated() {
                sendBounds.append("if case .\(inside)(.\(turn.swiftIdentifier)) = _action { "
                    + "return \(try capacity.ownerTurn(offset + 1)) }")
            }
        }
        let sendBoundsSource = sendBounds.isEmpty
            ? "public static func _sends(_: Action) -> SwiftTLA.LinkSlots { .none }"
            : """
            public static func _sends(_ _action: Action) -> SwiftTLA.LinkSlots {
                \(sendBounds.joined(separator: "\n"))
                return .none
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
        let observed = observedMembers(typeName: typeName, wires: wires, targetBinding: system.targetBinding)

        // The inside steps of a box, under its role. A box of `@Action` steps has none.
        for box in actions {
            surface.inside(box.handle, machine: box.machine, index: box.handle == ownRole ? nil : try position(box.handle),
                           copies: copies.contains(box.handle))
        }
        if let compiled { surface.inputs(try SwiftEmitter(model: compiled).publicInputs(), payload: "Model.StepInput") }
        // An @Outputs handler must cover every case. A member without one must have no effects.
        let handled = Set(system.handlers.map(\.memberHandle))
        let everyEffect = boxes.filter { !handled.contains($0.handle) }.map { member in
            "private enum \(name("_EveryEffectOf_" + member.handle)): \(member.machine).SystemEffects._EveryEffect {}"
        }

        var ownProperties = system.claims.compactMap { claim -> String? in
            if case .assumption = claim.kind { return nil }
            if case .constraint = claim.kind { return nil }
            if case .refinement(_, _, _, let formalName) = claim.kind { return formalName }
            return claim.name
        }
        // A model with a queue has the built-in queue claims.
        let queued = !wires.isEmpty
        if queued {
            ownProperties += [SystemFormalNames.overfillCheckName, SystemFormalNames.unacceptedCheckName,
                              SystemFormalNames.stuckCheckName]
        }
        let propertyCases = ownProperties.map { "case \(name($0))" }
            + boxes.map { "case \(name($0.handle))(\($0.machine).Property)" }

        let memberConfigurations = memberSettings.mapValues { "configuration: { _configuration in \($0) }," }
        let members = boxes.map { member in
            let role = name(member.handle), inside = name(WiredSystemSyntax.insideCaseName(member.handle))
            if let copy = roles[member.handle], copy.isCopies {
                return """
                SwiftTLA.SystemMember(copiesOf: \(member.machine).self, role: \(String(reflecting: member.handle)),
                    linked: \(copy.isLinked),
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
        func read(_ getter: String) -> String {
            system.reads.contains(getter) ? system.reads.expression(getter, on: "_model", query: "_query")
                : claimRead(getter, on: "_model", in: system)
        }
        // A claim's name in reports and comparisons is the exported operator's, which the export chooses. A generic
        // holder (a template) has no checked model and no exported module: its claims keep their authored names.
        let checkedModel = system.own?.checked.model
        let exported = try checkedModel.map { try FormalNames($0) }
        func formalClaim(_ swiftName: String, authored: String) throws -> String {
            guard let checkedModel, let exported else { return authored }
            guard let index = checkedModel.claims.firstIndex(where: { $0.name.unescapedSwift == swiftName }) else {
                throw SourceParseDiagnostic(message: "The claim '\(swiftName)' needs its checked declaration.", source: host)
            }
            return exported.claims[index].text
        }
        func formalRefinement(_ swiftName: String, authored: String) throws -> String {
            guard let checkedModel, let exported else { return authored }
            guard let index = checkedModel.refinements.firstIndex(where: { $0.name.unescapedSwift == swiftName }) else {
                throw SourceParseDiagnostic(message: "The refinement '\(swiftName)' needs its checked declaration.", source: host)
            }
            return exported.refinements[index].text
        }
        let actionConstraints = try system.actionConstraints.map { constraint in
            let method = constraint.check.name.unescapedSwift
            let label = try formalClaim(method, authored: constraint.check.name.tla ?? method)
            let check = system.reads.expression(method, on: "_model", query: "_query", arguments: "next: _next")
            return "(name: \(String(reflecting: label)), observesSystem: .\(constraint.observesSystem.rawValue), "
                + "allows: { _model, _next, _query in \(check) })"
        }
        var assumptions: [String] = []
        var constraints: [String] = []
        let claims = try system.claims.enumerated().compactMap { index, claim -> String? in
            let readsEnabledness: Bool
            if case .marked(_, let source?) = claim.kind {
                readsEnabledness = system.reads.contains(claim.name) || system.reads.contains(Name.unescaped(source))
            } else {
                readsEnabledness = system.reads.contains(claim.name)
            }
            let temporal = ".temporal(.\(name(claim.name)), name: \(String(reflecting: claim.name)), "
                + "observesSystem: .\(claim.observesSystem.rawValue)"
                + (readsEnabledness ? ", readsEnabledness: true" : "")
            // A temporal claim keeps its Swift name in the system's table; the others are exported operators.
            let formal: String
            switch claim.kind {
            case .assumption, .constraint, .invariant, .move: formal = try formalClaim(claim.name, authored: claim.formalName)
            default: formal = claim.name
            }
            switch claim.kind {
            case .assumption:
                assumptions.append("(name: \(String(reflecting: formal)), holds: { \(claimRead(claim.name, on: "$0", in: system)) })")
                return nil
            case .constraint:
                constraints.append("(name: \(String(reflecting: formal)), observesSystem: .\(claim.observesSystem.rawValue), "
                    + "holds: { _model, _query in \(read(claim.name)) })")
                return nil
            case .invariant:
                let check = system.reads.contains(claim.name) ? read(claim.name) : "Self._readInvariant\(index)(_model)"
                return ".invariant(.\(name(claim.name)), name: \(String(reflecting: formal)), "
                    + "swiftName: \(String(reflecting: claim.name)), observesSystem: .\(claim.observesSystem.rawValue)) "
                    + "{ _model, _query in \(check) }"
            case .move:
                return ".move(.\(name(claim.name)), name: \(String(reflecting: formal)), "
                    + "swiftName: \(String(reflecting: claim.name)), observesSystem: .\(claim.observesSystem.rawValue)) "
                    + "{ $1._swiftTLAPrevious_\(claim.name)($0, reading: $2) }"
            case .reachable:
                return ".reachable(.\(name(claim.name)), name: \(String(reflecting: claim.name)), "
                    + "observesSystem: .\(claim.observesSystem.rawValue)) { _model, _query in \(read(claim.name)) }"
            case .temporal:
                guard let observation = claim.observation else { return nil }
                let binding: String
                if observation.move != nil {
                    binding = ", move: { $0._swiftTLAMove\(index)($1, reading: $2) }"
                } else {
                    binding = ""
                }
                return "\(temporal), shape: \(observation.shape)\(binding)) { _model, _query in \(read(claim.name)) }"
            case .perId(let word, _, _):
                return "\(temporal), ids: { _model in _model._swiftTLAClaimIds_\(claim.name)() }, "
                    + "eachId: { .\(word)($0) }) { _model, _query in \(read(claim.name)) }"
            case .marked(let word, let source):
                let start = source.map { read(Name.unescaped($0)) + ", " } ?? ""
                let scopes = source == nil ? ".state" : ".state, .state"
                return "\(temporal), shape: .\(word)(\(scopes))) { _model, _query in .\(word)(\(start)\(read(claim.name))) }"
            case .refinement(let target, let behavior, let roles, let formalName):
                let fields = roles.keys.sorted().map { "\(String(reflecting: $0)): \(String(reflecting: roles[$0]!))" }
                let dictionary = fields.isEmpty ? "[:]" : "[" + fields.joined(separator: ", ") + "]"
                let exportedName = try formalRefinement(claim.name, authored: formalName)
                return ".refinement(.\(name(formalName)), name: \(String(reflecting: exportedName)), swiftName: \(String(reflecting: claim.name)), "
                    + "target: \(target)._checkerSubject, "
                    + "behavior: .\(behavior.rawValue), roles: \(dictionary)) { \(claimRead(claim.name, on: "$0", in: system)) }"
            }
        }
        func list(_ entries: [String]) -> String { entries.isEmpty ? "" : "\n" + entries.joined(separator: ",\n") + "\n" }
        // A network already owns the complete state. Read each box in slot order.
        // Never construct a partial owner and overwrite the children it initialized.
        let configured = !system.configuration.isEmpty
        let reads = boxes.enumerated().map { slot, member in
            let many = copies.contains(member.handle)
            let value: String
            if linkedHandles.contains(member.handle) {
                let read = many ? "_doors" : "_door"
                value = "try _models.\(read)(\(slot), of: \(system.members[slot].typeName).self, role: \(String(reflecting: member.handle)))"
            } else {
                value = "try _models.\(many ? "copies" : "model")(\(slot), as: \(member.machine).self)"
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
            """
        // A send from an owned copy carries the caller id to its own box,
        // whether that box consumes it locally or forwards a supplied link.
        // A descendant dictionary binds its own ids at insertion.
        let callers = (system.requirements + system.members).compactMap { member -> String? in
            guard !member.isCopies else { return nil }
            let field = "_model." + name(storage(member.handle))
            if member.isLinked { return "\(field)._bindCaller(_id)" }
            return """
                \(field)._swiftTLAStartCopy()
                \(member.typeName)._checkerSubject._bindCaller(&\(field), id: _id)
                """
        }
        let requirements = system.requirements.map { String(reflecting: $0.handle) }
        let bindings = try layout.routes.bindings.map { link in
            let box = try position(link.caller)
            let caller = system.members[box].typeName
            return "SwiftTLA.SystemLinkReference(box: \(box), requirement: \(caller)._swiftTLALink_\(link.requirement), "
                + "target: Model._swiftTLALink_\(link.target))"
        }
        let stores = boxes.enumerated().map { position, member in
            copies.contains(member.handle)
                ? "try _models.storedCopies(\(position), as: \(member.machine).self, _model.\(name(storage(member.handle))), bindings: _bindings)"
                : "try _models.stored(\(position), as: \(member.machine).self, _model"
                + ".\(name(storage(member.handle))))"
        }
        let effectFamily = system.own == nil ? "SwiftTLA.NoWiredEffects" : "Model.SystemEffects"
        // The own part's requests are the `@Outputs` enum's, as the gate read the holder's header.
        let requests = system.own?.checked.header?.output.map { $0.name + "Requests" }
        let outputDeclaration = """
            public typealias Output = \(requests.map { $0 + ".Declaration" } ?? "Never")
            public static func output(_ _request: SwiftTLA.TransitionEffectObservation) throws -> Output {
                \(requests.map { "try \($0)._output(_request)" } ?? "throw SwiftTLA.TransitionEffectError.invalidRequest")
            }
            """
        let accessors = try system.targetBinding ? "" : lexicalAccessors(system, sites: sites.handlers)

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
        let locations = system.claims.compactMap { claim in
            sites.invariants[claim.name].map { ".\(name(claim.name)): \($0)" }
        }
        let invariantLocations = locations.isEmpty ? "" : table(
            "authoredInvariantLocations", "[Property: SwiftTLA.AuthoredBranchLocation]", "[\(list(locations))]")
        let owner = try compiled.map { try directOwnerSource(system, compiled: $0, actionCount: surface.descriptions.count) } ?? noOwnerInputs
        return observed.declarations + configurationType + accessors + "\n" + """
        \(Gate.Record.holderBinding)

        \(queries.owner)
        \(system.own != nil ? "" : try initialValuesSource(system, memberSettings: memberSettings))

        public enum \(specification): SwiftTLA.SystemSpecification, \(queries.conformances) {
            \(queries.specification)
            public typealias Model = \(typeName)
            public static var _hasLinkedMembers: \(nativeBoolType) { Model._hasLinkedMembers }
            public static var _transport: Swift.WritableKeyPath<Model, SwiftTLA._InstalledTransport?>? {
                guard _hasLinkedMembers else { return nil }
                return \\Model._swiftTLATransport
            }
            \(sendBoundsSource)
            public static func _sends(_ _site: SwiftTLA._OwnedTurn) -> SwiftTLA.LinkSlots {
                \(try capacity.turn("_site", owned: true, physical: true, outboxes: outboxes))
            }
            public typealias Gateway = any \(typeName).Services
            \(configured ? "public typealias Configuration = \(typeName).Configuration" : "")
            \(refinementConfiguration)
            \(ownedStarts)
            \(networkStart(system))
            \(ownTypes)
            \(owner)

            public typealias SystemEffects = \(effectFamily)

            /// A holder publishes its own authored outputs. Its handlers consume member outputs.
            \(outputDeclaration)

            \(surface.source(propertyCases: propertyCases, ownProperties: ownProperties,
                extraProperties: specification + ".memberProperties"))

            public static var name: Swift.String { \(String(reflecting: typeName)) }

            \(table("members", "[SwiftTLA.SystemMember<\(specification)>]", "[\(list(members))]"))

            \(returnSites.joined(separator: "\n"))
            public static var _requirements: [String] { [\(list(requirements))] }
            public static var _ownerFieldNames: [\(nativeStringType)] {
                \(compiled == nil ? "[]" : "Model.__swifttlaFormalProjectionTokens.map { $0.description }")
            }
            \(ownerFairnessSource(system, compiled: compiled))
            \(hasTurnBindings ? """
                public static func _ownerBindings(_ _model: Model) -> [SwiftTLA._BoundTurn<OwnAction>]? {
                    Model._boundTurns(on: _model)
                }
                """ : "")
            public static var _bindings: [SwiftTLA.SystemLinkReference] { [\(list(bindings))] }
            public static var _links: [SwiftTLA.SystemLink] {
                [\(list(linkedDeclarations(system, links: links, layout: layout)))]
            }

            \(table("wires", "[SwiftTLA.SystemWire<\(specification)>]", "\(wireArray)"))
            \(table("handlers", "[SwiftTLA.SystemHandler<\(specification)>]", "[\(list(handlers))]"))
            public static var _valueSymmetry: SwiftTLA.ValueSymmetryRecord? { \(typeName)._swiftTLAValueSymmetry }


            \(everyEffect.joined(separator: "\n\n"))

            \(invariantLocations)
            \(table("claims", "[SwiftTLA.SystemClaim<\(specification)>]", "[\(list(claims))]"))
            \(table("_assumptions", "[SwiftTLA.SystemAssumption<\(typeName)>]", "[\(list(assumptions))]"))
            \(table("_stateConstraints", "[SwiftTLA.SystemStateConstraint<\(typeName)>]", "[\(list(constraints))]"))
            \(table("_actionConstraints", "[SwiftTLA.SystemActionConstraint<\(typeName)>]", "[\(list(actionConstraints))]"))

            public static var queueOverfill: Property? { \(queued ? "." + name(SystemFormalNames.overfillCheckName) : "nil") }
            public static var unacceptedMessage: Property? { \(queued ? "." + name(SystemFormalNames.unacceptedCheckName) : "nil") }
            public static var stuckMailbox: Property? { \(queued ? "." + name(SystemFormalNames.stuckCheckName) : "nil") }

            \(loading)

            \(callers.isEmpty ? "" : """
            public static func bindCaller<Caller>(_ _model: inout \(typeName), id _id: SwiftTLA.MemberID<Caller>) {
                \(callers.joined(separator: "\n"))
            }

            """)
            \(saysOwnOutputs(system) ? """
            public static func _said(_ _model: inout \(typeName)) -> [SwiftTLA.TransitionEffectObservation] {
                defer { _model._swiftTLAOutputs._said.removeAll() }
                return SwiftTLA._heldOutputs(_model._swiftTLAOutputs)
            }
            """ : "")

            public static func perform(_ _action: Action, on _model: inout \(typeName),
                                       choices _choices: SwiftTLA.ChoiceScript?, assertions _assertions: SwiftTLA._AuthoredAssertions?)
                throws -> SwiftTLA.TransitionEffectObservation? {
                \(performSource(compiled))
            }

            public static func store(_ _model: \(typeName), into _models: SwiftTLA.SystemModels) throws
                -> [SwiftTLA.SystemMemberState] {
                [\(stores.joined(separator: ",\n"))]
            }
        }
        """
    }

    /// Whether the model declares its own `@Outputs` enum, so that its own part says things.
    static func saysOwnOutputs(_ system: WiredSystemSyntax.System) -> Bool {
        system.own?.checked.header?.output != nil
    }

    /// What a claim of the model reads beside its state, and how `load` fills it in: `isIdle` for every model with
    /// members, and `pendingDeliveries`, a list of the generated `Delivery`, for one with wires. Both are read-only.
    /// `pendingDeliveries` and `Delivery` are private: the model's claims read them, and code outside the model cannot.
    /// A struct built for a step, which reads neither, keeps the stored values as they start.
    /// Finish newly inserted copies and deliver each copy's outputs by id.
    static func copiesTakes(
        _ member: WiredSystemSyntax.System.Member, handler: WiredSystemSyntax.Handler?, location: String?
    ) -> String {
        let machine = member.typeName + "._checkerSubject", storage = "self._" + member.handle
        guard let handler else {
            return """

                private mutating func _swiftTLATakeOutputs_\(member.handle)(
                    choices _choices: SwiftTLA.ChoiceScript?, assertions _assertions: SwiftTLA._AuthoredAssertions?
                ) {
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

            private mutating func _swiftTLATakeOutputs_\(member.handle)(
                    choices _choices: SwiftTLA.ChoiceScript?, assertions _assertions: SwiftTLA._AuthoredAssertions?
                ) {
                for _id in SwiftTLA._sortedCopyIDs(\(storage).keys) {
                    guard \(storage)[_id] != nil else { continue }
                    \(machine)._bindCaller(&\(storage)[_id]!, id: _id)
                    \(storage)[_id]!._swiftTLAStartCopy()
                    guard !\(storage)[_id]!._swiftTLAOutputs._said.isEmpty else { continue }
                    let _binding = \(storage)[_id]!._swiftTLAOutputs
                    let _said = _binding._said
                    \(storage)[_id]!._swiftTLAOutputs._said.removeAll(keepingCapacity: true)
                    for _output in _said {
                        _assertions?.consumed(_output, of: _binding,
                            from: \(String(reflecting: member.handle)), handler: \(String(reflecting: handler.method)),
                            location: \(location ?? "nil"), copy: _id.description)
                        do {
                            try SwiftTLA._authoredStep(`\(handler.method)`(_output, from: _id,
                                _swiftTLAChoices: _choices, _swiftTLAAssertions: _assertions))
                        } catch {
                            SwiftTLA._failOwnedOutputs(error, in: &_swiftTLARequests)
                            return
                        }
                    }
                }
            }
            """
    }

    /// The getters the plugin's target binding reads in another file, so the model's own file forwards them: each
    /// private or fileprivate claim, and each marked claim's `from:` source, with the Swift type to forward it as.
    package static func forwardedReads(_ system: WiredSystemSyntax.System) -> [(name: String, type: String)] {
        var reads: [String: String] = [:]
        for claim in system.claims {
            if case .marked(_, let source?) = claim.kind, !system.reads.contains(Name.unescaped(source)) {
                reads[Name.unescaped(source)] = "Swift.Bool"
            }
            guard claim.declaration.modifiers.contains(where: { ["private", "fileprivate"].contains($0.name.text) }),
                  let type = claim.declaration.bindings.first?.typeAnnotation?.type.trimmedDescription else { continue }
            reads[claim.name] = type
        }
        return reads.keys.sorted().map { ($0, reads[$0]!) }
    }

    package static func forwardedRead(_ name: String) -> String { "_swiftTLARead_claim_" + name }

    /// How generated code reads a claim's getter on `receiver`: in the target binding, through the model file's forwarder.
    static func claimRead(_ name: String, on receiver: String, in system: WiredSystemSyntax.System) -> String {
        guard system.targetBinding, forwardedReads(system).contains(where: { $0.name == name }) else {
            return receiver + ".`" + name + "`"
        }
        return receiver + "." + forwardedRead(name)
    }

    private static func observedMembers(typeName: String, wires: [WireSource], targetBinding: Bool)
        -> (declarations: String, loads: String) {
        func name(_ identifier: String) -> String { "`" + identifier + "`" }
        var declarations = """
            /// Whether the model is idle: no message waits on any wire at any depth inside it, and none of its inside
            /// steps (a delivery, or a turn of a member's process) can run. Read in a claim; the machine's `isIdle`
            /// answers the same outside it.
            var isIdle: SwiftTLA.TLAValue.BooleanLiteralType { _swiftTLAIsIdle }
            \(targetBinding ? "" : "private var _swiftTLAIsIdle = false")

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
                    guard let _copy, let id = \(id)(formalValue: _copy) else {
                        throw SwiftTLA.ModelCompositionError.invalidCopyID(member: _member,
                                                                          expected: Swift.String(reflecting: \(id).self), value: _copy)
                    }
                    self = .\(delivery)(id)
                """)
            } else {
                cases.append("case \(delivery)")
                reads.append("case \(endpoint): self = .\(delivery)")
            }
        }
        declarations += """
            /// One pending door request or service output, including a directed result.
            \(targetBinding ? "" : "private ")enum Delivery: Hashable, Sendable {
                \(cases.joined(separator: "\n"))

                /// Decode the bound wire directly so optional outboxes cannot shift subsequent endpoints.
                init(_member: SwiftTLA.TLAValue.IntegerLiteralType, _ output: SwiftTLA.TLAValue.BooleanLiteralType,
                     _ _copy: SwiftTLA.TLAValue?) throws {
                    switch (_member, output) {
                    \(reads.joined(separator: "\n"))
                    default: throw SwiftTLA.ModelCompositionError.unknownWire(member: _member, output: output)
                    }
                }
            }

            /// The messages in physical wire order, oldest first on each.
            /// A member's wires are its own: only the member's claims read its `pendingDeliveries`.
            \(targetBinding ? "" : "private var pendingDeliveries: [Delivery] { _swiftTLAPendingDeliveries }")
            \(targetBinding ? "" : "private var _swiftTLAPendingDeliveries: [Delivery] = []")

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
        let first = system.own == nil ? 0 : 1
        let owned = system.members.filter { !$0.isLinked }.enumerated()
        // A member's turn goes through the member's property, so its outputs reach the `@Outputs(of:)` method; a copy's
        // goes through the dictionary, to the copy the turn names.
        var take = owned.map { offset, member in
            let property = system.targetBinding ? "&$0" : "&_root[_swiftTLAChild_\(member.handle): _choices, assertions: _assertions]"
            let target = member.isCopies ? "&$0" : property
            let turn = "SwiftTLA._takeOwnedTurn(_turn, on: \(target), includeStutters: true, choices: _choices, assertions: _assertions)"
            let dispatch = member.isCopies ? "SwiftTLA._takeOwnedCopyTurn(_turn, on: \(property)) { try \(turn) }" : turn
            let routed = system.targetBinding
                ? "try _root._swiftTLAWith_\(member.handle)(choices: _choices, assertions: _assertions) { try \(dispatch) }"
                : "try \(dispatch)"
            return """
                case \(first + offset):
                    return try SwiftTLA._takeOwnedMove(on: &self, includeStutters: _includeStutters) { _root in
                        \(routed)
                    }
                """
        }
        if system.own?.hasProcess == true {
            let turn = hasTurnBindings
                ? ".init(site: _turn.turn, action: SwiftTLA._boundAction(_turn, as: Self.Action.self))"
                : "_turn.turn"
            take.insert("""
                case 0:
                    return try Self._heldTake(\(turn), on: &self, includeStutters: _includeStutters,
                                              services: _services, choices: _choices, assertions: _assertions)
                """, at: 0)
        }

        guard system.own?.actions.isEmpty == false else { return (take, "return false") }
        let apply = """
            guard case ._input(let _request) = _input,
                  _admitted || \(systemSpecificationName)._acceptsArguments(_input, on: self, refusals: _choices?.refusals) else { return false }
            return SwiftTLA._stepInPlace(choices: _choices) {
                _ = try self._performStep(_request, choices: _choices, assertions: _assertions)
                return true
            } == true
            """
        return (take, apply)
    }

    /// Settings affect identity. Only the owner's fields and each child's state under its role
    /// appear in the formal record.
    static func ownedFormal(_ system: WiredSystemSyntax.System) -> String {
        // A lexical holder can lack the full formal model. Use the same compiled
        // process layout as SystemSnapshot's embedded projection.
        let frame = system.own?.hasProcess == true
            ? ", position: \(systemSpecificationName)._ownerPosition?.field, locals: \(systemSpecificationName)._ownerLocals"
            : ""
        let members = system.members.filter { !$0.isLinked }.map { member in
            let role = "self.`\(member.handle)`"
            let value = member.isCopies ? "SwiftTLA._LinkedFormal.copies(\(role)) { $0._linkedFormal }" : role + "._linkedFormal"
            return ".init(\(String(reflecting: member.handle)), \(value))"
        }
        let fields = members.isEmpty ? "" : ", members: [\n" + members.joined(separator: ",\n") + "\n]"
        return """

            @_documentation(visibility: internal)
            public var _linkedFormal: SwiftTLA.TLAValue {
                SwiftTLA._LinkedFormal.record(try? SwiftTLA._heldFormal(Self.self, self)\(frame)\(fields))
            }

            """
    }

    /// The export's names of the turns of the holder’s own process: each its `@Step`'s.
    /// Its own part is box 0, and the holder numbers the turns from 1.
    static func ownTurnNames(_ system: WiredSystemSyntax.System) -> String {
        guard let turns = system.own?.processes.flatMap({ $0.plan?.turns ?? [] }), !turns.isEmpty else { return "" }
        let cases = turns.enumerated().map { "case \($0.offset + 1): return \(String(reflecting: $0.element.method.tla ?? $0.element.name))" }
        return "if _turn.box == 0 {\nswitch _turn.turn {\n\((cases + ["default: break"]).joined(separator: "\n"))\n}\n}\nreturn "
    }

    /// The name of each member's turn in a holder of owned members, by the member's box: its role, then the member's
    /// own name for the turn (`_ownedTurnName`), as the export writes it.
    static func memberTurnNames(_ system: WiredSystemSyntax.System) -> String {
        let first = system.own == nil ? 0 : 1
        let cases = system.members.filter({ !$0.isLinked }).enumerated().map { offset, member in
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
        var current: [String] = []
        var refuses: [String] = []
        var cases: [String] = []
        let own = compiled?.insideTurnActions ?? []
        if !own.isEmpty {
            current.append("case 0: return self._currentOwnTurn(_turn)")
            refuses.append("case 0: return self._ownTurnRefuses(_turn)")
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
        for (index, member) in system.members.filter({ !$0.isLinked }).enumerated() {
            let name = WiredSystemSyntax.insideCaseName(member.handle)
            // The child action can be Never. Pass the case constructor itself so
            // an inert member does not generate an unreachable closure body.
            let action = "SwiftTLA._ownedMemberAction(\(member.typeName).self, _turn)"
            let lift = "_SwiftTLASystem.Action.`\(name)`"
            let projected = member.isCopies ? "_turn._copyAction(\(action), using: \(lift))" : "\(action).map(\(lift))"
            cases.append("case \(index + first): return \(projected)")
            let value = "self.`\(system.storage(member.handle))`"
            let test = member.isCopies ? """
                guard let _child = _turn._copy(in: \(value)) else { return false }
                return _child._turnIsCurrent(_turn._memberSite)
                """ : "return \(value)._turnIsCurrent(_turn._memberSite)"
            current.append("case \(index + first): \(test)")
            if !member.isCopies { refuses.append("case \(index + first): return \(value)._turnRefuses(_turn._memberSite)") }
        }
        return """
            @_documentation(visibility: internal)
            public func _turnIsCurrent(_ _turn: _Turn) -> Swift.Bool {
                switch _turn.box {
                \((current + ["default: return false"]).joined(separator: "\n"))
                }
            }
            @_documentation(visibility: internal)
            public func _turnRefuses(_ _turn: _Turn) -> Swift.Bool {
                switch _turn.box {
                \((refuses + ["default: return false"]).joined(separator: "\n"))
                }
            }
            @_documentation(visibility: internal)
            public static func _ownedAction(_ _turn: _Turn) -> _SwiftTLASystem.Action? {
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
        let owned = system.members.filter { !$0.isLinked }
        let hasCopies = owned.contains(where: \.isCopies)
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
                    try _visit(_turn.owned(number: 1, box: 0))
                }
                _number += Self._heldTurns.count
                """]
        }
        for (offset, member) in owned.enumerated() {
            let storage = "self.`\(system.storage(member.handle))`"
            let box = first + offset
            if !hasCopies {
                fixed.append("guard SwiftTLA._appendOwnedTurns(\(member.typeName).self, box: \(box), to: &_list) else { return nil }")
            }
            let value = member.isCopies ? "\(storage)[_id]!" : storage
            let copy = member.isCopies ? "_id" : "nil"
            let visit = "try SwiftTLA._visitOwnedTurns(\(value), box: \(box), copy: \(copy), number: &_number, _visit)"
            visits.append(member.isCopies ? "for _id in SwiftTLA._sortedCopyIDs(\(storage).keys) { \(visit) }" : visit)
        }
        let observations = owned.enumerated().map { offset, member in
            let field = "&self.`\(system.storage(member.handle))`"
            let observe = member.isCopies ? "observeCopies" : "observe"
            return "_enabled.\(observe)(\(field), box: \(first + offset))"
        }
        let list = hasCopies || hasTurnBindings ? "nil" : """
            {
                \(fixed.isEmpty ? "let" : "var") _list: [_Turn] = []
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
                \(visits.isEmpty ? "let" : "var") _number = 1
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
        let hasNested: Bool
        private let silent: Bool
        private let source: Syntax

        package init(
            effects: OperationEffects?, receipt: (module: String, record: Gate.Record)?,
            links: [String], outputs: Bool, source: some SyntaxProtocol, holds: Bool = false
        ) {
            self.effects = effects
            self.receipt = receipt
            self.links = links
            self.hasNested = holds && (effects.map { $0.operations.values.contains { !$0.nested.isEmpty } } ?? (receipt != nil))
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
            // The symbol already encodes its module, owner, digest, operation and destination.
            // A client type may shadow its own module name.
            return receipt.record.demandName(module: receipt.module, operation: operation, link: link)
        }

        private func nested(_ operation: String?, site: String? = nil) throws -> String {
            guard hasNested else { return "" }
            if let effects {
                if let site {
                    let network = operation != nil
                    guard let body = effects.turnSelector(site: site, link: nil, owned: network,
                                                          physical: network, nested: true) else {
                        throw missingDemand("a turn", link: nil)
                    }
                    return ", nested: { () -> [SwiftTLA.LinkSlots.Nested] in\n\(body)\n}()"
                }
                guard let operation, let row = effects.operations[operation] else { throw missingDemand("an input", link: nil) }
                return ", nested: " + row.nestedInboxes
            }
            guard let receipt else { throw missingDemand("a nested inbox", link: nil) }
            let name = receipt.record.demandName(module: receipt.module, operation: operation, link: "$nested")
            return ", nested: " + name + (site.map { "(\($0))" } ?? "")
        }

        /// The dispatch and the receipt use the same one-based owner turn.
        /// Different process sites can call the same authored method.
        func ownerTurn(_ site: Int) throws -> String {
            let entries = try links.map { link -> String in
                let value: String
                if let effects {
                    guard let row = effects.turns.first(where: { $0.key.roles.isEmpty && $0.key.number == site }),
                          let count = row.value.demand(for: link) else { throw missingDemand("turn \(site)", link: link) }
                    value = String(count)
                } else {
                    guard let receipt else { throw missingDemand("turn \(site)", link: link) }
                    let name = receipt.record.demandName(module: receipt.module, operation: nil, link: link)
                    value = "\(name)(\(site))"
                }
                return value
            }
            return "SwiftTLA.LinkSlots([0, " + entries.joined(separator: ", ") + "]" + (try nested(nil, site: String(site))) + ")"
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
            if silent && !hasNested { return "SwiftTLA.LinkSlots.none" }
            let values = try ([nil] + links.map(Optional.some)).map { try bound(operation, link: $0) }
            return "SwiftTLA.LinkSlots([\(values.joined(separator: ", "))]\(try nested(operation)))"
        }

        package func turn(_ site: String, owned: Bool, physical: Bool = false, outboxes: [String] = []) throws -> String {
            if silent && !(physical && hasNested) { return "SwiftTLA.LinkSlots.none" }
            let values = try ([nil] + (links + outboxes).map(Optional.some)).map { link -> String in
                if let effects {
                    guard let body = effects.turnSelector(site: site, link: link, owned: owned, physical: physical) else {
                        throw missingDemand("a turn", link: link)
                    }
                    return "{ () -> \(nativeIntType) in\n\(body)\n}()"
                }
                guard let receipt else { throw missingDemand("a turn", link: link) }
                let name = receipt.record.demandName(module: receipt.module, operation: physical ? "$network" : nil, link: link)
                return "\(name)(\(site))"
            }
            let extra = physical ? try nested("$network", site: site) : ""
            return "SwiftTLA.LinkSlots([\(values.joined(separator: ", "))]\(extra))"
        }

        var unknown: String {
            "SwiftTLA.LinkSlots([" + Array(repeating: Self.missing, count: links.count + 1).joined(separator: ", ") + "])"
        }
    }

    /// One structural walk for every holder. A linked instance owns its state
    /// elsewhere in the composition. Only owned values are part of this key.
    package static func holderFields(_ type: String, read: [String], settings: [String], members: [String]) -> String {
        let own = settings.map { "visitor.setting { $0.`\($0)` }" }
        let children = members.map { name in
            let field = ".`\(name)`"
            return "visitor.setting { SwiftTLA._ownedIdentity($0\(field)) }"
        }
        return """
            @_documentation(visibility: internal)
            public static func _heldFields<Visitor: SwiftTLA._HeldFieldVisitor<\(type)>>(
                into visitor: inout Visitor
            ) throws(Visitor.Failure) {
                \((read + own + children).joined(separator: "\nif visitor.finished { return }\n"))
            }
            """
    }

    /// All holders expose their authored inputs and owned turns. Wire delivery and
    /// return addressing belong to the network, never to the holder's outbox.
    static func linkedModelSource(_ system: WiredSystemSyntax.System, host: StructDeclSyntax, own compiled: MacroCompilation?,
                                  hasTurnBindings: Bool, capacity: Capacity) throws -> String {
        let cases = inPlaceStepSource(system, hasTurnBindings: hasTurnBindings)
        let oldest = compiled?.requiresOldestFirst == true ? "true"
            : system.members.map { "\($0.typeName)._requiresOldestFirst" }.joined(separator: " || ")
        let childChoices = system.members.filter { !$0.isLinked }.map { "\($0.typeName)._inputCanChoose" }
        let mayChoose = system.own?.chooses == true ? "true"
            : childChoices.isEmpty ? "false" : childChoices.joined(separator: " || ")
        let says = saysOwnOutputs(system)
        // A purely owned holder with no output has no destination to reserve.
        let operations = system.own?.actions ?? []
        let sendCases = says && !operations.isEmpty ? """
            if case ._input(let _request) = _input {
                return SwiftTLA.LinkSlots([Self.plan(of: _request).toHolder])
            }
            """ : ""
        let namesOutput = host.memberBlock.members.contains { $0.decl.as(EnumDeclSyntax.self)?.name.text == "Output" }
        let inputDemand = system.holdsOnlyOwned
            ? sendCases + "\nreturn " + (says ? capacity.unknown : "SwiftTLA.LinkSlots.none")
            : "\(systemSpecificationName)._sends(_input)"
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
        let outputs = says ? """
            @_documentation(visibility: internal)
            public static func _ownedObservation(_ _output: _Said) -> SwiftTLA.TransitionEffectObservation? {
                _Outputs._observation(_output)
            }
            """ : ""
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
            @_documentation(visibility: internal)
            public typealias _Input = _SwiftTLASystem.Action
            @_documentation(visibility: internal)
            public static var _inputCanChoose: SwiftTLA.TLAValue.BooleanLiteralType { \(mayChoose) }
            @_documentation(visibility: internal)
            public static var _requiresOldestFirst: SwiftTLA.TLAValue.BooleanLiteralType { \(oldest.isEmpty ? "false" : oldest) }
            @_documentation(visibility: internal)
            public typealias _Turn = SwiftTLA._OwnedTurn
            \(ownedActionSource(system, compiled: compiled, hasTurnBindings: hasTurnBindings))
            @_documentation(visibility: internal)
            public typealias _Said = \(systemSpecificationName).Output
            \(says && !namesOutput ? "public typealias Output = _Said" : "")
            @_documentation(visibility: internal)
            public static func _sends(_ _turn: _Turn) -> SwiftTLA.LinkSlots {
                \(try capacity.turn("_turn", owned: true))
            }
            \(says ? try capacity.plan(operations) : "")
            @_documentation(visibility: internal)
            public static func _sends(_ _input: _Input) -> SwiftTLA.LinkSlots {
                \(inputDemand)
            }
            \(said)
            \(ownedTurnsSource(system, hasTurnBindings: hasTurnBindings, generic: host.genericParameterClause != nil))
            @_documentation(visibility: internal)
            public mutating func _take(_ _turn: _Turn, includeStutters _includeStutters: \(nativeBoolType),
                                       services _services: SwiftTLA.ServiceCalls?, choices _choices: SwiftTLA.ChoiceScript?,
                                       assertions _assertions: SwiftTLA._AuthoredAssertions?) throws -> \(nativeBoolType) {
                \(take)
            }
            @_documentation(visibility: internal)
            public mutating func _apply(_ _input: _Input, admitted _admitted: \(nativeBoolType),
                                        choices _choices: SwiftTLA.ChoiceScript?, assertions _assertions: SwiftTLA._AuthoredAssertions?)
                -> \(nativeBoolType) {
                \(cases.apply)
            }
            @_documentation(visibility: internal)
            public static func _linkedName(_ _turn: _Turn) -> SwiftTLA.TLAValue.StringLiteralType {
                \(ownTurnNames(system))\(memberTurnNames(system))
            }
            \(outputs)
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

/// Holders and their checked specializations expose the same typed inputs and member turns.
struct WiredActionSurface {
    var actionCases: [String] = []
    var descriptions: [String] = []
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

    /// One typed input distinguishes external calls from deliveries and turns.
    /// Keep the authored action's equality, including formal enum aliases.
    mutating func inputs(_ operations: [SwiftEmitter.PublicInput], payload: String = "OwnAction") {
        guard !operations.isEmpty else { return }
        actionCases.append("case _input(\(payload))")
        descriptions.append("case ._input(let action): SwiftTLA._reportValue(action)")
        for operation in operations {
            let name = operation.name
            guard !operation.fields.isEmpty else {
                actionCases.append("public static var \(name): Self { ._input(.\(name)) }")
                continue
            }
            var parameters: [String] = [], arguments: [String] = []
            for (position, field) in operation.fields.enumerated() {
                parameters.append("\(field.label) _a\(position): \(field.type)")
                let prefix = field.label == "_" ? "" : Name.unescaped(field.label) + ": "
                arguments.append("\(prefix)_a\(position)")
            }
            actionCases.append("""
                public static func \(name)(\(parameters.joined(separator: ", "))) -> Self {
                    ._input(.\(name)(\(arguments.joined(separator: ", "))))
                }
                """)
        }
    }

    private func escaped(_ name: String) -> String { "`" + name + "`" }

    func source(propertyCases: [String], ownProperties: [String], extraProperties: String) -> String {
        """
        /// Authored inputs, queue deliveries and internal turns.
        public enum Action: Hashable, Sendable, CustomStringConvertible {
            \(actionCases.joined(separator: "\n"))

            public var description: SwiftTLA.TLAValue.StringLiteralType {
                switch self {
                \(descriptions.joined(separator: "\n"))
                }
            }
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

/// Rewrites an authored type for one concrete holder: each generic parameter becomes its argument, and a member's
/// `Input`/`Reply` becomes the `StepInput`/`StepReply` its specialization declares.
final class ConcreteRecordArguments: SyntaxRewriter {
    let substitutions: [String: TypeSyntax]
    let modelParameters: Set<String>

    init(_ substitutions: [String: TypeSyntax], modelParameters: Set<String> = []) {
        self.substitutions = substitutions
        self.modelParameters = modelParameters
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: MemberTypeSyntax) -> TypeSyntax {
        guard let parameter = node.baseType.as(IdentifierTypeSyntax.self),
              parameter.genericArgumentClause == nil, modelParameters.contains(parameter.name.sourceIdentifierName),
              node.genericArgumentClause == nil else { return super.visit(node) }
        switch node.name.sourceIdentifierName {
        case "Input", "Reply":
            return super.visit(node.with(\.name, .identifier("Step" + node.name.text)))
        default:
            return super.visit(node)
        }
    }

    override func visit(_ node: IdentifierTypeSyntax) -> TypeSyntax {
        if node.genericArgumentClause == nil, let type = substitutions[node.name.sourceIdentifierName] { return type }
        return super.visit(node)
    }
}
