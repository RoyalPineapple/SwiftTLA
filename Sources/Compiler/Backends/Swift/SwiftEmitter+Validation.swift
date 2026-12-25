import SwiftTLACompilerSupport
import SwiftParser
import SwiftSyntax
import SwiftTLA

extension SwiftEmitter {
    func propertyIdentityDeclarations() throws -> [DeclSyntax] {
        let properties = program.layout.properties
        let names = properties.map(\.formalName)
        let identifiers = properties.map { propertyCases[$0.id]! }
        let cases = identifiers.map { "case \($0)" }.joined(separator: "\n")
        let projections = zip(identifiers, names).map {
            ".\($0.0): \(String(reflecting: $0.1))"
        }.joined(separator: ",\n")
        let displayNames = properties.map { program.layout.propertyDisplayName($0.id) ?? $0.declaration.name }
        let displayProjections = zip(identifiers, displayNames).map {
            ".\($0.0): \(String(reflecting: $0.1))"
        }.joined(separator: ",\n")
        let swiftNames = model.surface.authoredStruct?.claimSwiftNames ?? [:]
        let swiftNameProjections = properties.compactMap { property -> String? in
            guard let swiftName = swiftNames[property.declaration.name] ?? swiftNames[property.formalName] else { return nil }
            return ".\(propertyCases[property.id]!): \(String(reflecting: swiftName))"
        }
        let locations = properties.compactMap { property -> String? in
            guard property.declaration.kind == .invariant,
                  let location = model.surface.invariantLocations[property.declaration.name] else { return nil }
            return ".\(propertyCases[property.id]!): \(location)"
        }
        var declarations = try nativeDeclarations("""
        public enum Property: Hashable, CaseIterable, Sendable {
            \(cases)
        }
        public static var formalPropertyNames: [Property: \(nativeStringType)] {
            [\(identifiers.isEmpty ? ":" : projections)]
        }
        public static var propertyDisplayNames: [Property: \(nativeStringType)] {
            [\(identifiers.isEmpty ? ":" : displayProjections)]
        }
        public static var claimSwiftNames: [Property: \(nativeStringType)] {
            [\(swiftNameProjections.isEmpty ? ":" : swiftNameProjections.joined(separator: ",\n"))]
        }
        """)
        declarations += try valueSymmetryDeclarations()
        if !locations.isEmpty {
            declarations += try nativeDeclarations("""
            public static var authoredInvariantLocations: [Property: SwiftTLA.AuthoredBranchLocation] {
                [\(locations.joined(separator: ",\n"))]
            }
            """)
        }
        return declarations
    }

    /// The machine's `_valueSymmetryFacts()`: what the compiler proved about swapping the cases of the model's plain
    /// enums, with the configured sets of cases read from the machine's configuration.
    private func valueSymmetryDeclarations() throws -> [DeclSyntax] {
        guard let authored = model.surface.authoredStruct else { return [] }
        guard let symmetry = authored.valueSymmetry else {
            // The macro read this declaration alone and could not resolve it, such as a type another file declares.
            // The plugin's reading of the whole module recorded the facts.
            let settings = program.layout.parameters.isEmpty ? "nil" : "try configuration.formalParameters()"
            return try nativeDeclarations("""
            public func _valueSymmetryFacts() throws -> SwiftTLA.ValueSymmetryModelFacts<Property> {
                guard let record = \(model.typeName)._swiftTLAValueSymmetry else { return .unknown }
                return record.facts(properties: Self.formalPropertyNames, swiftNames: Self.claimSwiftNames, settings: \(settings))
            }
            """)
        }
        let properties = program.layout.properties
        func property(_ name: String) -> String? {
            properties.first { $0.formalName == name || $0.declaration.name == name }.map { "." + propertyCases[$0.id]! }
        }
        var readsConfiguration = false
        let enums = try symmetry.enums.map { facts -> String in
            let cases = facts.cases.map { text, modelValue in
                "SwiftTLA.TLAValue.\(modelValue ? "constant" : "string")(\(String(reflecting: text)))"
            }
            let claims = facts.claims.sorted { $0.key < $1.key }.compactMap { name, cases in
                property(name).map { "\($0): [\(cases.map(String.init).joined(separator: ", "))]" }
            }
            let settings = try facts.settings.map { swiftName -> String in
                guard let parameter = program.layout.parameters.first(where: { $0.reference.name == swiftName }),
                      let formalName = program.binderNames[parameter.binder] else {
                    throw unsupported("unresolved configuration parameter: \(swiftName)")
                }
                readsConfiguration = true
                return "_settings.value(for: SwiftTLA._nativeFormalProjectionToken(validating: \(String(reflecting: formalName)))!) ?? .set([])"
            }
            return """
            SwiftTLA.ValueSymmetryFacts<Property>(cases: [\(cases.joined(separator: ", "))],
                fixed: [\(facts.fixed.map(String.init).joined(separator: ", "))],
                claims: [\(claims.isEmpty ? ":" : claims.joined(separator: ", "))],
                choosesAmong: \(facts.choosesAmong), isSymmetric: \(facts.isSymmetric),
                settings: [\(settings.joined(separator: ", "))])
            """
        }
        let texts = symmetry.texts.map { "[\($0.sorted().map { String(reflecting: $0) }.joined(separator: ", "))]" } ?? "nil"
        return try nativeDeclarations("""
        public func _valueSymmetryFacts() throws -> SwiftTLA.ValueSymmetryModelFacts<Property> {
            \(readsConfiguration ? "let _settings = try configuration.formalParameters()" : "")
            return SwiftTLA.ValueSymmetryModelFacts(enums: [\(enums.joined(separator: ",\n"))], texts: \(texts))
        }
        """)
    }

    private func viewAdmissionSource() -> String {
        let checks = model.api.variables.flatMap { field -> [String] in
            let value = "machine.state." + field.swiftIdentifier
            let path = String(reflecting: "state." + field.argumentLabel)
            let sourceCheck = "try SwiftTLA._nativeValidateViewInitialValue(\(value), path: \(path))"
            let id = field.id
            if case .zeroBasedSequence = program.layout.variables[id.ordinal].authoredSwiftType {
                return ["_ = try \(value)._checkingOffsets()", sourceCheck]
            }
            return [sourceCheck]
        }
        return """
        private static func __swifttlaValidateViewStart(_ machine: Machine) throws {
            \(checks.joined(separator: "\n"))
        }
        """
    }

    /// The machine's check hooks: its views, its fairness groups, its starts and its public-action expectations, each
    /// selected by position. The library's one `CheckRequest` calls them; nothing scenario-shaped is generated.
    mutating func validationDeclarations() throws -> [DeclSyntax] {
        guard model.namespace else { return [] }
        let fragments = NativeExpressionFragments()
        expressionFragments = fragments
        defer { expressionFragments = nil }
        let hasConfiguration = !program.layout.parameters.isEmpty
        let projectionSlots = Dictionary(uniqueKeysWithValues: program.layout.variables.sorted {
            $0.formalName.utf8.lexicographicallyPrecedes($1.formalName.utf8)
        }.enumerated().map { ($0.element.id, $0.offset) })
        var viewRuns: [String] = []
        var captures: [String] = []
        var viewProjections: [String] = []
        var viewDeclarations: [String] = []
        var needsViewAdmission = false
        var viewNames: [String] = []
        for (index, named) in program.behavior.namedViews.enumerated() {
            guard let property = model.surface.authoredStruct?.views[named.name] else {
                throw unsupported("the checked state view \(named.name) has no Swift property")
            }
            viewNames.append(property.swiftName)
            let view = named.expression
            let usesFormalTupleKey = NativeTypeDeclarations.usesPublicTuple(view.resultType, authoredRecords: model.authoredStorageRecords)
            let viewKey = "__SwiftTLAViewKey\(index)"
            if usesFormalTupleKey {
                // A concrete Hashable witness lets Swift specialize nested collection probes in the model's module.
                viewDeclarations.append("""
                private struct \(viewKey): Hashable, Sendable {
                    let formal: SwiftTLA._NativeViewKey<\(try swiftType(view.resultType))>
                }
                """)
            }
            let checksAdmission = usesFormalTupleKey && model.authoredHeader?.state != nil
            needsViewAdmission = needsViewAdmission || checksAdmission
            // The validator supplies level one to admitted starts. Successor probes start at level two.
            let admission = checksAdmission ? ["if level == 1 { try Self.__swifttlaValidateViewStart(machine) }"] : []
            // Search and replay ask the same getter about the supplied snapshot.
            let parameters = hasConfiguration ? ", " + machineParameters : ""
            let arguments = hasConfiguration ? ", " + machineArguments : ""
            let read = "try SwiftTLA._nativeCheckedProjection(_model.`\(property.swiftName)`)"
            let body = authoredModelRead(read, needsEnabledness: property.needsEnabledness, configurationArguments: arguments)
            viewDeclarations.append("""
            private static func _readView\(index)(_ state: Snapshot\(parameters)) throws -> \(try swiftType(view.resultType)) {
                \(body)
            }
            """)
            let settings = hasConfiguration ? ", configuration: machine.configuration" : ""
            let identityValue = usesFormalTupleKey ? "\(viewKey)(formal: SwiftTLA._NativeViewKey(_view))" : "_view"
            let identity = (admission + [
                "let _view = try Self._readView\(index)(machine.snapshot\(settings))",
                "return \(identityValue)"
            ]).joined(separator: "\n")
            let slots = view.children.compactMap { child -> Int? in
                guard case .stateVariable(let id) = child.operation,
                      program.variableTypes[id] == child.resultType else { return nil }
                return projectionSlots[id]
            }
            let project: String
            if view.operation == .tupleLiteral, case .tuple(let types) = view.resultType,
               types == view.children.map(\.resultType), slots.count == types.count {
                viewDeclarations.append("private static let __swifttlaViewSlots\(index): [\(nativeIntType)] = \(slots)")
                project = "{ _ in .tupleFields(Self.__swifttlaViewSlots\(index)) }"
            } else {
                // The evaluated VIEW writes its formal value through the same typed walk as a state.
                let valueType = try swiftType(view.resultType)
                var sink = "__SwiftTLAProjectionSink"
                while valueType.contains(sink) { sink += "_" }
                viewDeclarations.append("""
                private struct __SwiftTLAViewValue\(index): SwiftTLA._NativeFormalValue {
                    let value: \(valueType)
                    func _visitFormalValue<\(sink): SwiftTLA._NativeProjectionSink>(into sink: inout \(sink)) throws {
                        try \(try formalVisit(view.resultType))(value, &sink)
                    }
                }
                """)
                let value = usesFormalTupleKey ? "identity.formal.value" : "identity"
                project = "{ identity in .evaluated(__SwiftTLAViewValue\(index)(value: \(value))) }"
            }
            captures.append("""
            case \(index):
                return try SwiftTLA.MachineValidator.capture(initialMachines: initialMachines, maximumStates: maximumStates,
                    checking: checking, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
                    fairness: fairness, identity: { machine, level in \(identity) }, _generatedView: true,
                    project: \(project), observe: observe)
            """)
            viewRuns.append("""
            case \(index):
                return try SwiftTLA.MachineValidator.run(initialOutcomes: initialOutcomes, maximumStates: maximumStates,
                    checking: checking, stopOnViolation: stopOnViolation,
                    stopOnReachability: stopOnReachability, fairness: fairness,
                    identity: { machine, level in \(identity) }, _generatedView: true, emit: emit)
            """)
            viewProjections.append("""
            case \(index):
                let _view = try Self._readView\(index)(snapshot\(arguments))
                return try SwiftTLA._nativeFormalProjection([
                    .init(token: SwiftTLA.TLAStateProjection.Token(validating: "View")!,
                          value: \(try formalValue("_view", type: view.resultType)))])
            """)
        }
        if needsViewAdmission { viewDeclarations.append(viewAdmissionSource()) }
        let configurationType = hasConfiguration ? "Configuration" : "SwiftTLA.EmptyModelConfiguration"
        let configurationArgument = hasConfiguration ? "configuration: configuration" : ""
        let profiles = program.behavior.fairnessProfiles
        let fairnessNames = profiles.map { model.surface.authoredStruct?.fairnessGroups[$0.name] ?? $0.name }
        var hooks: [String] = ["""
        public static var _modelDeclarationName: \(nativeStringType) { \(String(reflecting: model.typeName)) }
        public static var _compilationIdentity: \(nativeStringType) { \(String(reflecting: program.identity.value)) }
        public static func _starts(configuration: \(configurationType), sampled: \(nativeBoolType))
            throws -> SwiftTLA.InitialEvaluationOutcomes<Self> {
            \(hasRandomSubsetInitializer
                ? "if sampled { return .init(states: try Self.sampledInitialMachines(\(configurationArgument)), failures: []) }" : "")
            return try Self.initialOutcomes(\(configurationArgument))
        }
        """]
        if hasRandomSubsetInitializer { hooks.append("public static var _samplesStarts: \(nativeBoolType) { true }") }
        if !profiles.isEmpty {
            hooks.append("""
            public static var _fairnessGroupNames: [\(nativeStringType)] { \(fairnessNames) }
            public static var _formalFairnessGroupNames: [\(nativeStringType)] { \(profiles.map(\.name)) }
            public func _fairnessGroupConditions(_ group: \(nativeIntType)) throws -> [SwiftTLA.MachineFairnessCondition<Snapshot, Action>] {
                switch group {
                \(profiles.indices.map { "case \($0): return try _fairnessProfile\($0)Conditions()" }.joined(separator: "\n"))
                default: throw SwiftTLA.ExplorationError.configurationMismatch
                }
            }
            """)
        }
        if !viewRuns.isEmpty {
            let operators = program.behavior.namedViews.map(\.name)
            if operators != viewNames {
                hooks.append("public static var _formalViewNames: [\(nativeStringType)] { \(operators) }")
            }
            hooks.append("""
            public static var _viewNames: [\(nativeStringType)] { \(viewNames) }
            public static func _search(view: \(nativeIntType), initialOutcomes: SwiftTLA.InitialEvaluationOutcomes<Self>,
                maximumStates: \(nativeIntType),
                checking: SwiftTLA.ModelChecks<Property>, stopOnViolation: \(nativeBoolType), stopOnReachability: \(nativeBoolType),
                fairness: [SwiftTLA.MachineFairnessCondition<Snapshot, Action>],
                emit: (SwiftTLA.MachineValidationEvent<Self>) throws -> Void) throws -> SwiftTLA.MachineValidationSummary<Property> {
                switch view {
                \(viewRuns.joined(separator: "\n"))
                default: throw SwiftTLA.ExplorationError.configurationMismatch
                }
            }
            public static func _capture(view: \(nativeIntType), initialMachines: [Self], maximumStates: \(nativeIntType),
                checking: SwiftTLA.ModelChecks<Property>, stopOnViolation: \(nativeBoolType), stopOnReachability: \(nativeBoolType),
                fairness: [SwiftTLA.MachineFairnessCondition<Snapshot, Action>],
                observe: (SwiftTLA.MachineValidationObservation<Self>) throws -> Void) throws -> SwiftTLA.MachineValidationSummary<Property> {
                switch view {
                \(captures.joined(separator: "\n"))
                default: throw SwiftTLA.ExplorationError.configurationMismatch
                }
            }
            public func _viewProjection(_ view: \(nativeIntType), of snapshot: Snapshot, atLevel level: \(nativeIntType))
                throws -> SwiftTLA.TLAStateProjection {
                switch view {
                \(viewProjections.joined(separator: "\n"))
                default: throw SwiftTLA.ExplorationError.configurationMismatch
                }
            }
            """)
        }
        if model.supportsPublicActions {
            let publicFields = try model.api.variables.map { field in
                let name = program.layout.variables[field.id.ordinal].formalName
                let value = try formalValue(nativeStateValue(field.id, from: "state." + stateMemberNames[field.id]!),
                                            type: program.variableTypes[field.id]!)
                return ".init(token: SwiftTLA._nativeFormalProjectionToken(validating: \(String(reflecting: name)))!, value: \(value))"
            }.joined(separator: ",\n")
            let make = "try Self.makeMachine($0\(hasConfiguration ? ", configuration: configuration" : ""))"
            hooks.append("""
            private static func __swifttlaInteractionProjection(_ state: State) throws -> SwiftTLA.TLAStateProjection {
                try SwiftTLA._nativeFormalProjection([\(publicFields)])
            }
            public static func _formalInteractions(_ interactions: [Expect]) throws -> [SwiftTLA.FormalPublicActionContract] {
                try Expect._formalContracts(interactions, project: Self.__swifttlaInteractionProjection, call: Self._formalCall(for:))
            }
            public static func _checkInteractions(_ interactions: [Expect], configuration: \(configurationType))
                throws -> [SwiftTLA.PublicActionResult] {
                Expect._checkAll(interactions) { \(make) }
            }
            """)
        }
        return try fragments.declarations((viewDeclarations + hooks).joined(separator: "\n"))
    }
}
