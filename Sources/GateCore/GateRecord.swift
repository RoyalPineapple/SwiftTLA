import struct SwiftTLACheckedModel.Model
import SwiftSyntax

extension Gate.Result.Binding {
    package var dependencyImport: String {
        let needsAccess = !owner.stepResults.isEmpty || owner.authoredInputs?.isEmpty == false
        return "\(needsAccess ? "@_spi(SwiftTLABinding) " : "")import \(module)"
    }
}

extension Gate {
    /// Both the model macro and the build plugin see the declaration as Swift tokens.
    /// Ignore formatting and comments. Keep token boundaries and the enclosing Swift names.
    package struct Record: Sendable {
        package let name: String
        package let digest: String
        package let key: String

        /// The generated extension lives in a separate file and has no
        /// specialization parameters for an open generic declaration.
        package let canNameMachine: Bool
        package let canExtend: Bool
        /// A separate-file conformance has the visibility of the concrete
        /// receiver, even when a nested step enum is declared public.
        private enum Access: String, Sendable {
            case module = ""
            case package = "package "
            case exported = "public "
        }
        private let access: Access
        package var witnessAccess: String { access.rawValue }

        func canExpose(_ member: Self) -> Bool {
            switch access {
            case .module: true
            case .package: member.access != .module
            case .exported: member.access == .exported
            }
        }

        package static func stepAccess(_ name: String) -> String { "_swiftTLAStep_" + name }

        package static func namesMachine(_ declaration: some SyntaxProtocol) -> Bool {
            let item = Syntax(declaration)
            guard item.is(StructDeclSyntax.self) || item.is(EnumDeclSyntax.self) else { return true }
            guard item.as(StructDeclSyntax.self)?.genericParameterClause == nil,
                  item.as(EnumDeclSyntax.self)?.genericParameterClause == nil else { return false }
            return canExtend(item)
        }

        private static func canExtend(_ item: Syntax) -> Bool {
            guard item.is(StructDeclSyntax.self) || item.is(EnumDeclSyntax.self) else { return true }
            return item.asProtocol(WithModifiersSyntax.self)?.modifiers.contains {
                $0.name.text == "private" || $0.name.text == "fileprivate"
            } != true
        }

        /// Tuple labels participate in overload selection, without runtime
        /// metadata. A private model binds in its own file just like a public one.
        package func signature(module: String, parameter: Bool = false) -> String {
            let item = parameter ? "Swift.Void" : "()"
            return "(_source_\(fieldKey([module, key])): \(item), owner: \(item))"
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

        package init(_ model: some NamedDeclSyntax, file: String, enclosing: [String]) {
            name = (enclosing + [model.name.text]).joined(separator: ".")
            let ancestry = sequence(first: Syntax(model), next: \.parent)
            canNameMachine = ancestry.allSatisfy { Self.namesMachine($0) }
            canExtend = ancestry.allSatisfy(Self.canExtend)
            access = ancestry.reduce(into: Access.exported) { access, node in
                guard access != .module, node.is(StructDeclSyntax.self) || node.is(EnumDeclSyntax.self),
                      let declaration = node.asProtocol(WithModifiersSyntax.self) else { return }
                let levels = declaration.modifiers.map { $0.name.text }
                if levels.contains("package") {
                    access = .package
                } else if !levels.contains("public") && !levels.contains("open") {
                    access = .module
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
}

extension Gate.Result {
    /// Each imported nominal holder has exactly one conformance per client.
    /// The client compiler supplies complete, checked members by receipt key.
    /// Missing entries leave the original binding receipt alone.
    package func machineBindings(clientModule: String, _ render: (Binding) throws -> (members: String, fields: String, shared: String)) throws -> String {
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
            declarations.append(binding.specialization(clientModule: clientModule, role: role, argument: argument,
                                                       access: access, members: emitted.members))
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
        let constraints = demands.sorted().map { "\($0): Swift.Hashable & SwiftTLA.TLAValueType" }
        let holder = module + "." + template.name
        let requirement = payloads.isEmpty
            ? "SwiftTLA.Model, SwiftTLA.SystemMemberModel, SwiftTLA._LinkedComposable"
                + (constraints.isEmpty ? "" : " where " + constraints.joined(separator: ", "))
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
                static func _apply(_ action: Action, on model: inout Model, admitted: Swift.Bool,
                                   choices: SwiftTLA.ChoiceScript?, assertions: SwiftTLA._AuthoredAssertions?) -> Swift.Bool
                static func _turns<E: Swift.Error>(_ model: Model, _ visit: (SwiftTLA._OwnedTurn) throws(E) -> Void) throws(E)
                static func _turnIsCurrent(_ turn: SwiftTLA._OwnedTurn, on model: Model) -> Swift.Bool
                static func _ownedAction(_ turn: SwiftTLA._OwnedTurn) -> Action?
                static func _turnName(_ turn: SwiftTLA._OwnedTurn) -> Swift.String
                static func _finished(_ model: Model) -> Swift.Bool
                static func _take(_ turn: SwiftTLA._OwnedTurn, on model: inout Model, includeStutters: Swift.Bool,
                                  choices: SwiftTLA.ChoiceScript?, assertions: SwiftTLA._AuthoredAssertions?) throws -> Swift.Bool
            }
            \(storage)
            @_documentation(visibility: internal)
            public protocol \(role): \(receiver) {
                associatedtype \(role)Plan: \(role)Operations where \(role)Plan.Model == \(holder)<Self>
                nonisolated static var \(role)Reduction: SwiftTLA._ModelReduction<\(holder)<Self>> { get }
            }
            extension \(holder): SwiftTLA.CheckableModel, SwiftTLA.SystemMemberModel,
                SwiftTLA._LinkedModel, SwiftTLA._LinkedComposable
                where \(parameter): \(role) {
                \(members)
                public typealias _SwiftTLASystem = \(parameter).\(role)Plan
                public typealias Configuration = _SwiftTLASystem.Configuration
                \(Gate.Record.applicationSurface(configured: true))
                public nonisolated static var _swiftTLAReduction: SwiftTLA._ModelReduction<Self> { \(parameter).\(role)Reduction }
                public nonisolated static var _boundReduction: SwiftTLA._ModelReduction<Self>? { _swiftTLAReduction }
            }
            """
    }

    fileprivate func specialization(clientModule: String, role: String, argument: String, access: String, members: String) -> String {
        // Compare only declarations compiled independently of the specialization.
        let holder = "\(module).\(template.name)<\(argument)>"
        var checks = ["\(holder)._swiftTLADeclaration?.digest == \(String(reflecting: template.digest))"]
        for receiver in receivers {
            checks.append("\(receiver.name)._swiftTLAValueSymmetry != nil")
            checks.append("\(receiver.name)._swiftTLADeclaration?.digest == \(String(reflecting: receiver.digest))")
        }
        return """
            @_documentation(visibility: internal)
            \(access)enum \(machineScope) {
                \(members)
            }
            extension \(argument): \(role) {
                \(access)typealias \(role)Plan = \(machineScope)._SwiftTLASystem
                \(access)nonisolated static var \(role)Reduction: SwiftTLA._ModelReduction<\(holder)> {
                    let checked: SwiftTLA._ModelReduction<\(holder)> = .resolving(\(alias.signature(module: clientModule)))
                    guard \(checks.joined(separator: ",\n            ")) else {
                        return .init(name: checked.declaration.name, digest: checked.declaration.digest, symmetry: nil)
                    }
                    return checked
                }
            }
            """
    }
}

extension Gate {
    /// A model's `Model.valueSymmetries` as Swift source: claims by Swift name, settings by formal name.
    package static func symmetrySource(_ model: Model) -> String {
        func list<T>(_ values: some Sequence<T>, _ text: (T) -> String) -> String { values.map(text).joined(separator: ", ") }
        let enums = model.valueSymmetries.map { symmetry in
            let cases = list(symmetry.type.cases) { ".\($0.isModelValue ? "constant" : "string")(\(String(reflecting: $0.text)))" }
            let claims = symmetry.claims.map { key, cases -> (String, [Int]) in
                let name = switch key {
                case .claim(let index): model.claims[index].name
                case .temporal(let index): model.temporals[index].name
                }
                return (name.unescapedSwift, cases.sorted())
            }.sorted { $0.0 < $1.0 }
            let claimText = claims.isEmpty ? ":" : list(claims) { "\(String(reflecting: $0.0)): [\(list($0.1, String.init))]" }
            let settings = list(symmetry.settings) { String(reflecting: model.settings[$0].name.tla ?? model.settings[$0].name.unescapedSwift) }
            return ".init(cases: [\(cases)], fixed: [\(list(symmetry.fixed.sorted(), String.init))], claims: [\(claimText)], "
                + "choosesAmong: \(symmetry.choosesAmong), isSymmetric: \(symmetry.isSymmetric), settings: [\(settings)])"
        }
        let texts = model.valueTexts.map { "[\(list($0.sorted()) { String(reflecting: $0) })]" } ?? "nil"
        return ".init(enums: [\(enums.joined(separator: ", "))], texts: \(texts))"
    }
}

extension Gate.Record {
    /// Ordinary and specialized holders expose the same value to application code.
    package static func applicationSurface(configured: Bool) -> String {
        let subject = "SwiftTLA.SystemSnapshot<_SwiftTLASystem>"
        let settings = "_SwiftTLASystem.Configuration"
        let seeded = configured ? "configuredWith settings: \(settings), " : ""
        let arguments = configured ? "configuredWith: settings, " : ""
        return """
        public static var _checkerSubject: \(subject).Type { \(subject).self }
        public typealias Actor = SwiftTLA.MachineActor<\(subject)>

        public init(configuredWith settings: \(settings)) throws {
            self = try \(subject)(configuredWith: settings)._applicationValue(\\Self._swiftTLATransport)
        }
        public init(\(seeded)using generator: inout some SwiftTLA._NativeRandomNumberGenerator) throws {
            self = try \(subject)(\(arguments)using: &generator)._applicationValue(\\Self._swiftTLATransport)
        }
        public func isEnabled(_ input: _SwiftTLASystem.Action) throws -> Swift.Bool {
            try \(subject)._installedValue(self, transport: \\Self._swiftTLATransport).isEnabled(input)
        }
        public func connect(_ receive: @escaping (_SwiftTLASystem.Output, Self) -> Swift.Void,
                            isolation: isolated any Swift.Actor = #isolation) throws -> SwiftTLA.MachineSession<\(subject)> {
            try \(subject)._installedValue(self, transport: \\Self._swiftTLATransport).connect(receive, isolation: isolation)
        }
        @discardableResult
        public mutating func send(_ input: _SwiftTLASystem.Action) throws -> [_SwiftTLASystem.Output] {
            try \(subject)._withValue(&self, transport: \\Self._swiftTLATransport) { try $0.send(input) }
        }
        @discardableResult
        public mutating func send(_ input: _SwiftTLASystem.Action,
                                  using generator: inout some SwiftTLA._NativeRandomNumberGenerator) throws -> [_SwiftTLASystem.Output] {
            try \(subject)._withValue(&self, transport: \\Self._swiftTLATransport) { try $0.send(input, using: &generator) }
        }
        """
    }
}
