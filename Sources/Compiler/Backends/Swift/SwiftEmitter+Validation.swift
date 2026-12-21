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
        if !locations.isEmpty {
            declarations += try nativeDeclarations("""
            public static var authoredInvariantLocations: [Property: SwiftTLA.AuthoredBranchLocation] {
                [\(locations.joined(separator: ",\n"))]
            }
            """)
        }
        return declarations
    }

    /// The Swift name of the `@StateView` property the view at validation index `index` reads, when the machine loads the
    /// author's struct. Nil for a view a scenario writes inline, and for one that keeps its generated evaluation.
    private func authoredViewProperty(at index: Int) -> String? {
        let named = index - program.behavior.validationScenarios.count
        guard program.behavior.namedViews.indices.contains(named) else { return nil }
        return model.surface.authoredStruct?.views[program.behavior.namedViews[named].name]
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
        guard program.behavior.validationScenarios.isEmpty else {
            throw unsupported("an inline validation scenario; check the model with #check")
        }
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
        for (index, view) in program.behavior.validationViews {
            let previousCheckingLevelName = checkingLevelName
            checkingLevelName = "level"
            defer { checkingLevelName = previousCheckingLevelName }
            // The identity closure reads one machine's snapshot; the view projection reads `snapshot`.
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
            // A named view of a model that steps through its methods reads the author's own `@StateView` property. The
            // author's value becomes the generated value type the way an authored state field does.
            let identityProjections: [String]
            let identityValue: String
            let projections: [String]
            let projected: String
            if let property = authoredViewProperty(at: index) {
                let arguments = machineArguments.isEmpty ? "" : ", " + machineArguments
                let convert = "let _view = try SwiftTLA._nativeCheckedProjection(_model.`\(property)`) as \(try swiftType(view.resultType))"
                identityProjections = ["let _model = try Self._authoredModel(machine.snapshot\(arguments))", convert]
                identityValue = usesFormalTupleKey ? "\(viewKey)(formal: SwiftTLA._NativeViewKey(_view))" : "_view"
                projections = ["let _model = try Self._authoredModel(snapshot\(arguments))", convert]
                projected = "_view"
            } else {
                (identityProjections, identityValue) = try projectingStateOnce(of: "machine.snapshot.") { emitter in
                    let value = try emitter.expression(view, state: "machine.snapshot.")
                    return usesFormalTupleKey ? "\(viewKey)(formal: SwiftTLA._NativeViewKey(\(value)))" : value
                }
                (projections, projected) = try projectingStateOnce(of: "snapshot.") { emitter in
                    try emitter.expression(view, state: "snapshot.")
                }
            }
            // The search's identity closure is static, so it reads the configuration of the machine it is given.
            let readsConfiguration = hasConfiguration && (identityProjections + [identityValue]).contains { $0.contains("configuration") }
            let identityStatements = admission + (readsConfiguration ? ["let configuration = machine.configuration"] : [])
                + identityProjections
            let identity = identityStatements.isEmpty
                ? identityValue : (identityStatements + ["return \(identityValue)"]).joined(separator: "\n")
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
                    fairness: fairness, identity: { machine, level in \(identity) },
                    project: \(project), observe: observe)
            """)
            viewRuns.append("""
            case \(index):
                return try SwiftTLA.MachineValidator.run(initialOutcomes: initialOutcomes, maximumStates: maximumStates,
                    checking: checking, stopOnViolation: stopOnViolation,
                    stopOnReachability: stopOnReachability, fairness: fairness,
                    identity: { machine, level in \(identity) }, emit: emit)
            """)
            viewProjections.append("""
            case \(index):
                \(projections.joined(separator: "\n"))
                return try SwiftTLA._nativeFormalProjection([
                    .init(token: SwiftTLA.TLAStateProjection.Token(validating: "View")!,
                          value: \(try formalValue(projected, type: view.resultType)))])
            """)
        }
        if needsViewAdmission { viewDeclarations.append(viewAdmissionSource()) }
        let configurationType = hasConfiguration ? "Configuration" : "SwiftTLA.EmptyModelConfiguration"
        let configurationArgument = hasConfiguration ? "configuration: configuration" : ""
        let viewNames = program.behavior.namedViews.map { model.surface.authoredStruct?.views[$0.name] ?? $0.name }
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
