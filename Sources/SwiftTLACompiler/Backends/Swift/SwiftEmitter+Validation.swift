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
        guard model.loadsAuthoredState, program.behavior.namedViews.indices.contains(named) else { return nil }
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

    mutating func validationDeclarations() throws -> [DeclSyntax] {
        guard model.namespace || !program.behavior.validationScenarios.isEmpty else { return [] }
        let fragments = NativeExpressionFragments()
        expressionFragments = fragments
        defer { expressionFragments = nil }
        let properties = program.layout.properties
        let identifiers = properties.map { propertyCases[$0.id]! }
        let hasConfiguration = !program.layout.parameters.isEmpty
        var scenarios: [String] = []
        let projectionSlots = Dictionary(uniqueKeysWithValues: program.layout.variables.sorted {
            $0.formalName.utf8.lexicographicallyPrecedes($1.formalName.utf8)
        }.enumerated().map { ($0.element.id, $0.offset) })
        var viewRuns: [String] = []
        var captures: [String] = []
        var viewProjections: [String] = []
        var viewDeclarations: [String] = []
        var needsViewAdmission = false
        var postconditionCases: [String] = []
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
                identityProjections = ["let _model = try Machine._authoredModel(machine.snapshot\(arguments))", convert]
                identityValue = usesFormalTupleKey ? "\(viewKey)(formal: SwiftTLA._NativeViewKey(_view))" : "_view"
                projections = ["let _model = try Machine._authoredModel(snapshot\(arguments))", convert]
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
            let identityStatements = admission + identityProjections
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
                return try MachineValidator.capture(initialMachines: initialMachines, maximumStates: maximumStates,
                    checking: checking, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
                    fairness: fairness, identity: { machine, level in \(identity) },
                    project: \(project), observe: observe)
            """)
            viewRuns.append("""
            case \(index):
                return try MachineValidator.run(initialOutcomes: initialOutcomes, maximumStates: maximumStates,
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
        for postcondition in program.behavior.validationPostconditions {
            let previousCheckingDiameterName = checkingDiameterName
            checkingDiameterName = "summary.maximumLevel"
            defer { checkingDiameterName = previousCheckingDiameterName }
            postconditionCases.append("case \(postcondition.index): return \(try expression(postcondition.expression, state: ""))")
        }
        for (index, scenario) in program.behavior.validationScenarios.enumerated() {
            let bindings = try program.layout.parameters.map { parameter in
                guard let value = scenario.bindings[parameter.binder] else {
                    throw unsupported("missing scenario binding: \(parameter.reference.name)")
                }
                let field = parameter.reference.name
                let native = try expression(value, state: "")
                let authored = try authoredConfigurationValue(native, field: field, type: program.bindingTypes[parameter.binder]!)
                return "\(field): \(authored)"
            }.joined(separator: ", ")
            let expectations = zip(properties, identifiers).compactMap { property, identifier in
                scenario.expectations[property.id].map { ".\(identifier): .\($0.rawValue)" }
            }.joined(separator: ", ")
            let deadlock = scenario.deadlockExpectation.map { ".\($0.rawValue)" } ?? "nil"
            let postcondition = scenario.postcondition.map {
                "(index: \(index), name: \(String(reflecting: $0.name)), expectation: .\($0.expectation.rawValue))"
            } ?? "nil"
            let symmetry = scenario.symmetry.map { String(reflecting: "Symm\($0.variableName)") } ?? "nil"
            let profileName = scenario.fairnessProfileIndex.map {
                String(reflecting: program.behavior.fairnessProfiles[$0].name)
            } ?? "nil"
            let checkingMode = switch scenario.checkingMode {
            case .exhaustive: ".exhaustive"
            case .decisiveCounterexample: ".decisiveCounterexample"
            case .simulation(let traces, let maximumDepth):
                ".simulation(traces: \(traces), maximumDepth: \(maximumDepth))"
            }
            let interactionArgument: String
            if !model.supportsPublicActions {
                interactionArgument = ""
            } else if scenario.publicActionNames.isEmpty {
                interactionArgument = "interactions: [],"
            } else {
                interactionArgument = "interactions: \(try publicActionSelection(scenario.publicActionNames, in: model)),"
            }
            scenarios.append("""
            ValidationScenario(name: \(String(reflecting: scenario.name)),
                displayName: \(String(reflecting: scenario.displayLabel ?? scenario.name)),
                \(hasConfiguration ? "configuration: \(model.authoredHeader?.configuration == nil || !model.constrainedConfigurationFields.isEmpty ? "try " : "")Configuration(\(bindings))," : "")
                \(interactionArgument)
                checkingMode: \(checkingMode),
                behavior: .\(scenario.behavior.rawValue),
                selectedSymmetry: \(symmetry),
                selectedFairnessProfile: \(scenario.fairnessProfileIndex.map(String.init) ?? "nil"),
                selectedFairnessProfileName: \(profileName),
                selectedView: \(scenario.view == nil ? "nil" : String(index)),
                selectedPostcondition: \(postcondition),
                expectations: [\(expectations.isEmpty ? ":" : expectations)],
                deadlockExpectation: \(deadlock))
            """)
        }
        let arguments = hasConfiguration ? "configuration: configuration" : ""
        let hasRandomSubset = hasRandomSubsetInitializer
        let viewReportCases = program.behavior.namedViews.enumerated().map {
            "case \(program.behavior.validationScenarios.count + $0.offset): return \(String(reflecting: $0.element.name))"
        }
        var reportMetadata: [String] = []
        if !viewReportCases.isEmpty {
            reportMetadata.append("""
            public var selectedViewName: \(nativeStringType)? {
                switch selectedView {
                \(viewReportCases.joined(separator: "\n"))
                default: return nil
                }
            }
            """)
        }
        if hasRandomSubset {
            reportMetadata.append("""
            public var usesSampledInitialStates: \(nativeBoolType) {
                if case .simulation = checkingMode { return true }
                return false
            }
            """)
        }
        let reportDeclarations = reportMetadata.isEmpty ? "" : "\n" + reportMetadata.joined(separator: "\n")
        let sampledInitialOutcomes = hasRandomSubset
            ? "if usesSampledInitialStates { return try .init(states: \(model.machineTypeName).sampledInitialMachines(\(arguments)), failures: []) }"
            : ""
        let publicFields = try (model.supportsPublicActions ? model.api.variables : []).map { field in
            let name = program.layout.variables[field.id.ordinal].formalName
            let value = try formalValue(nativeStateValue(field.id, from: "state." + stateMemberNames[field.id]!), type: program.variableTypes[field.id]!)
            return ".init(token: SwiftTLA._nativeFormalProjectionToken(validating: \(String(reflecting: name)))!, value: \(value))"
        }.joined(separator: ",\n")
        let makeInteractionMachine = "try Machine.makeMachine($0\(hasConfiguration ? ", configuration: configuration" : ""))"
        // Only a namespaced machine declares the PublicDispatchMachine conformance.
        let checkInteractions = model.namespace
            ? "Machine.Expect._checkAll(interactions) { \(makeInteractionMachine) }"
            : """
            interactions.map {
                $0._check(make: { \(makeInteractionMachine) }, send: { try $0.send($1) }, state: { $0.state })
            }
            """
        let interactions = model.supportsPublicActions ? """
            let interactions: [Machine.Expect]
            private static func interactionProjection(_ state: Machine.State) throws -> SwiftTLA.TLAStateProjection {
                try SwiftTLA._nativeFormalProjection([\(publicFields)])
            }
            public func formalInteractions() throws -> [SwiftTLA.FormalPublicActionContract] {
                try Machine.Expect._formalContracts(interactions, project: Self.interactionProjection, call: Machine._formalCall(for:))
            }
            public func checkPublicActions() throws -> [SwiftTLA.PublicActionResult] {
                \(checkInteractions)
            }
        """ : ""
        let set = swiftCollectionName("Set")
        let canFreeze = model.namespace && program.variableTypes.values.contains {
            if case .dictionary(.string, .int) = $0 { return true }
            return false
        }
        let peerAPI: String
        if model.namespace {
            let viewNames = program.behavior.namedViews.map(\.name)
            let viewCases = GeneratedMachineAPI.generatedIdentifiers(viewNames, fallback: "view").enumerated().map {
                "case `" + $0.element + "` = " + String(program.behavior.validationScenarios.count + $0.offset)
            }.joined(separator: "\n")
            let symmetries = program.symmetryNames
            let cases = GeneratedMachineAPI.generatedIdentifiers(symmetries, fallback: "symmetry")
            let symmetryCases = zip(cases, symmetries).map { "case `" + $0.0 + "` = " + String(reflecting: "Symm" + $0.1) }.joined(separator: "\n")
            let profiles = program.behavior.fairnessProfiles
            let profileParameter = profiles.isEmpty ? "" : ", fairness: Fairness? = nil"
            let profile = profiles.isEmpty ? "nil" : "fairness?.rawValue"
            let ordinal = profiles.isEmpty ? "nil" : "fairness.map { Fairness.allCases.firstIndex(of: $0)! }"
            let profileCases = profiles.map { "case `" + $0.name + "` = " + String(reflecting: $0.name) }.joined(separator: "\n")
            let postconditions = program.behavior.namedPostconditions
            let postconditionType: String
            if postconditions.isEmpty {
                postconditionType = ""
            } else {
                let cases = postconditions.enumerated().map {
                    "case `\($0.element.swiftName)` = \(program.behavior.validationScenarios.count + $0.offset)"
                }.joined(separator: "\n")
                let names = postconditions.map {
                    "case .`\($0.swiftName)`: return \(String(reflecting: $0.name))"
                }.joined(separator: "\n")
                postconditionType = """
                public enum Postcondition: \(nativeIntType), Sendable {
                    \(cases)
                    fileprivate var formalName: \(nativeStringType) {
                        switch self {
                        \(names)
                        }
                    }
                }
                """
            }
            let postconditionOption = postconditions.isEmpty ? ""
                : ", postcondition: Postcondition? = nil, expectingPostcondition: SwiftTLA.ValidationExpectation = .satisfied"
            let postconditionSelection = postconditions.isEmpty ? "nil"
                : "postcondition.map { (index: $0.rawValue, name: $0.formalName, expectation: expectingPostcondition) }"
            let searchParameter = canFreeze ? ", freezing: SwiftTLA.FreezeOnFirstHit<Machine.State>? = nil" : ""
            let searchArgument = canFreeze ? ", globalFreeze: freezing?.policy" : ""
            let options = (viewNames.isEmpty ? "" : ", view: View? = nil")
                + (symmetries.isEmpty ? "" : ", symmetry: Symmetry? = nil")
                + profileParameter + searchParameter
                + (model.supportsPublicActions ? ", expectations: [Machine.Expect] = []" : "")
            let fairnessDeclaration = profiles.isEmpty ? ""
                : "public enum Fairness: \(nativeStringType), CaseIterable, Sendable { " + profileCases + " }"
            let runOptions = options + postconditionOption
            let runInputs = "_ name: \(nativeStringType), label: \(nativeStringType)? = nil, "
                + (hasConfiguration ? "configuration: Configuration, " : "")
            peerAPI = """
            \(viewNames.isEmpty ? "" : "public enum View: \(nativeIntType), Sendable { " + viewCases + " }")
            \(symmetries.isEmpty ? "" : "public enum Symmetry: \(nativeStringType), Sendable { " + symmetryCases + " }")
            \(fairnessDeclaration)\(postconditionType.isEmpty ? "" : "\n" + postconditionType)
            fileprivate var isExternal = false
            public func externalRunParameters() throws -> SwiftTLA.TLAStateProjection? {
                guard isExternal else { return nil }
                return try \(hasConfiguration ? "configuration.formalParameters()" : "SwiftTLA._nativeFormalProjection([])")
            }
            public static func run(\(runInputs)checking: \(set)<Property>,
                expectingViolations: \(set)<Property> = [], deadlock: SwiftTLA.ValidationExpectation? = .satisfied,
                checkingMode: SwiftTLA.ValidationCheckingMode = .exhaustive, behavior: SwiftTLA.ModelBehavior = .specification\(runOptions)) -> Self {
                Self(name: name, displayName: label ?? name, \(hasConfiguration ? "configuration: configuration," : "")
                    \(model.supportsPublicActions ? "interactions: expectations," : "")
                    checkingMode: checkingMode,
                    behavior: behavior, selectedSymmetry: \(symmetries.isEmpty ? "nil" : "symmetry?.rawValue"), selectedFairnessProfile: \(ordinal),
                    selectedFairnessProfileName: \(profile), selectedView: \(viewNames.isEmpty ? "nil" : "view?.rawValue"),
                    selectedPostcondition: \(postconditionSelection),
                    expectations: SwiftTLA._nativeValidationExpectations(checking: checking, expectingViolations: expectingViolations),
                    deadlockExpectation: deadlock\(searchArgument), isExternal: true)
            }
            """
        } else { peerAPI = "" }
        let registry = scenarios.isEmpty ? "" : """
        public static func validationScenarios() throws -> [ValidationScenario] {
            [\(scenarios.joined(separator: ",\n"))]
        }
        """
        let freezeArgument = canFreeze ? ", globalFreeze: globalFreeze" : ""
        let declarations = try fragments.declarations("""
        public struct ValidationScenario: ModelValidationScenario {
            public typealias Machine = \(model.machineTypeName)
            public static var modelDeclarationName: \(nativeStringType) { \(String(reflecting: model.typeName)) }
            public typealias Property = \(model.machineTypeName).Property
            public var compilationIdentity: \(nativeStringType) { \(String(reflecting: program.identity.value)) }
            public let name: \(nativeStringType)
            public let displayName: \(nativeStringType)
            \(hasConfiguration ? "public let configuration: Configuration" : "")
            \(interactions)
            public var checking: ModelChecks<Property> {
                .init(properties: \(set)(expectations.keys), checkDeadlock: deadlockExpectation != nil\(freezeArgument))
            }
            public let checkingMode: ValidationCheckingMode
            public let behavior: ModelBehavior
            public let selectedSymmetry: \(nativeStringType)?
            let selectedFairnessProfile: \(nativeIntType)?
            public let selectedFairnessProfileName: \(nativeStringType)?
            let selectedView: \(nativeIntType)?
            fileprivate let selectedPostcondition: (index: \(nativeIntType), name: \(nativeStringType), expectation: ValidationExpectation)?
            public var postconditionName: \(nativeStringType)? { selectedPostcondition?.name }
            public var postconditionExpectation: ValidationExpectation? { selectedPostcondition?.expectation }
            public let expectations: [Property: ValidationExpectation]
            public let deadlockExpectation: ValidationExpectation?
            \(canFreeze ? "fileprivate var globalFreeze: SwiftTLA.GlobalFreeze? = nil" : "")
            \(peerAPI)
            \(viewDeclarations.joined(separator: "\n"))
            public var selectedViewOperator: \(nativeStringType)? { selectedView.map { "__SwiftTLAView" + \(nativeStringType)($0) } }
            public var usesView: \(nativeBoolType) { selectedView != nil }\(reportDeclarations)
            public var enumeratesAllInitialStates: \(nativeBoolType) { !usesSampledInitialStates }

            public func postconditionSatisfied(after summary: MachineValidationSummary<Property>) throws -> \(nativeBoolType)? {
                guard case .exhausted = summary.completion else { return nil }
                switch selectedPostcondition?.index {
                \(postconditionCases.joined(separator: "\n"))
                case nil: return nil
                default: throw ExplorationError.configurationMismatch
                }
            }

            public func initialOutcomes() throws -> SwiftTLA.InitialEvaluationOutcomes<Machine> {
                \(sampledInitialOutcomes)
                return try \(model.machineTypeName).initialOutcomes(\(arguments))
            }
            public func initialMachines() throws -> [\(model.machineTypeName)] {
                let outcome = try initialOutcomes()
                return try SwiftTLA._completeNativeInitialOutcomes(outcome)
            }
            public var formalPropertyNames: [Property: \(nativeStringType)] {
                Machine.formalPropertyNames
            }
            public func fairnessConditions(on machine: Machine) throws -> [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] {
                switch selectedFairnessProfile {
                \(program.behavior.fairnessProfiles.indices.map { index in
                    "case \(index): return try machine._fairnessProfile\(index)Conditions()"
                }.joined(separator: "\n"))
                case nil: return try machine.fairnessConditions()
                default: throw ExplorationError.configurationMismatch
                }
            }
            public func runValidation(initialMachines: [Machine], maximumStates: \(nativeIntType), checking: ModelChecks<Property>,
                stopOnViolation: \(nativeBoolType), stopOnReachability: \(nativeBoolType),
                fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] = [],
                emit: (MachineValidationEvent<Machine>) throws -> Void) throws -> MachineValidationSummary<Property> {
                try runValidation(initialOutcomes: .init(states: initialMachines, failures: []),
                    maximumStates: maximumStates, checking: checking,
                    stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability, fairness: fairness, emit: emit)
            }
            public func runValidation(initialOutcomes: SwiftTLA.InitialEvaluationOutcomes<Machine>, maximumStates: \(nativeIntType),
                checking: ModelChecks<Property>, stopOnViolation: \(nativeBoolType), stopOnReachability: \(nativeBoolType),
                fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] = [],
                emit: (MachineValidationEvent<Machine>) throws -> Void) throws -> MachineValidationSummary<Property> {
                switch selectedView {
                \(viewRuns.joined(separator: "\n"))
                case nil:
                    return try MachineValidator.run(initialOutcomes: initialOutcomes, maximumStates: maximumStates,
                        checking: checking, stopOnViolation: stopOnViolation,
                        stopOnReachability: stopOnReachability, fairness: fairness, emit: emit)
                default: throw ExplorationError.configurationMismatch
                }
            }
            public func captureValidation(initialMachines: [Machine], maximumStates: \(nativeIntType), checking: ModelChecks<Property>,
                stopOnViolation: \(nativeBoolType), stopOnReachability: \(nativeBoolType),
                fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
                observe: (MachineValidationObservation<Machine>) throws -> Void) throws -> MachineValidationSummary<Property> {
                switch selectedView {
                \(captures.joined(separator: "\n"))
                case nil:
                    return try MachineValidator.capture(initialMachines: initialMachines, maximumStates: maximumStates,
                        checking: checking, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
                        fairness: fairness, observe: observe)
                default: throw ExplorationError.configurationMismatch
                }
            }
            public func formalIdentityProjection(of snapshot: Machine.Snapshot, using machine: Machine,
                atLevel level: \(nativeIntType)) throws -> SwiftTLA.TLAStateProjection {
                switch selectedView {
                \(viewProjections.joined(separator: "\n"))
                case nil:
                    return try machine.formalProjection(of: snapshot)
                default: throw ExplorationError.configurationMismatch
                }
            }
        }
        \(registry)
        """)
        return declarations
    }
}

/// The expectations a scenario selects, constructed from the arguments the model's `Expect`
/// declarations were written with.
func publicActionSelection(_ names: [String], in model: MacroCompilation) throws -> String {
    let expectations = try names.map { name in
        guard let arguments = model.publicActionArguments[name] else {
            throw CompilationDiagnostic(code: .unknownReference, stage: .rendering, path: "Expect.\(name)",
                expected: "an Expect declared in this specification", actual: "no declaration with that name",
                nextSafeAction: "Declare the Expect in the specification that selects it.")
        }
        return "Self.Expect(\(String(reflecting: name)), \(arguments))"
    }
    return "[" + expectations.joined(separator: ", ") + "]"
}
