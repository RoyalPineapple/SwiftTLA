import SwiftTLACompilerSupport
import SwiftParser
import SwiftSyntax
import SwiftTLA

extension NativeSwiftEmitter {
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
        return try nativeDeclarations("""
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
        var postconditionCases: [String] = []
        for (index, view) in program.behavior.validationViews {
            let previousCheckingLevelName = checkingLevelName
            checkingLevelName = "level"
            defer { checkingLevelName = previousCheckingLevelName }
            let identity = try expression(view, state: "machine.snapshot.")
            let projected = try expression(view, state: "snapshot.")
            let slots = view.children.compactMap { child -> Int? in
                guard case .stateVariable(let id) = child.operation,
                      program.variableTypes[id] == child.resultType else { return nil }
                return projectionSlots[id]
            }
            let project: String
            if view.operation == .tupleLiteral, case .tuple(let types) = view.resultType,
               types == view.children.map(\.resultType), slots.count == types.count {
                project = "{ _ in .tupleFields(\(slots)) }"
            } else {
                let value = try formalValue("identity", type: view.resultType)
                project = "{ identity in .evaluated(try SwiftTLA._nativeFormalProjection([.init(token: SwiftTLA._nativeFormalProjectionToken(validating: \"View\")!, value: \(value))])) }"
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
                return try SwiftTLA._nativeFormalProjection([
                    .init(token: SwiftTLA.TLAStateProjection.Token(validating: "View")!,
                          value: \(try formalValue(projected, type: view.resultType)))])
            """)
        }
        for (index, scenario) in program.behavior.validationScenarios.enumerated() {
            if let postcondition = scenario.postcondition {
                var pending = [postcondition]
                var visitedFunctions: Set<ResolvedFunctionID> = []
                while let current = pending.popLast() {
                    switch current.operation {
                    case .stateVariable, .checkingLevel, .checkingRegister, .setCheckingRegister,
                         .enabledAction, .nextState, .stutteringStep:
                        throw unsupported("postcondition depends on model state or a state-level checking value")
                    case .call(let id) where visitedFunctions.insert(id).inserted:
                        pending.append(program[id].body)
                    default: break
                    }
                    pending.append(contentsOf: current.children)
                }
                let previousCheckingDiameterName = checkingDiameterName
                checkingDiameterName = "summary.maximumLevel"
                defer { checkingDiameterName = previousCheckingDiameterName }
                postconditionCases.append("case \(index): return \(try expression(postcondition, state: ""))")
            }
            let bindings = try program.layout.parameters.map { parameter in
                guard let value = scenario.bindings[parameter.binder] else {
                    throw unsupported("missing scenario binding: \(parameter.reference.name)")
                }
                let field = parameter.reference.name
                let native = try expression(value, state: "")
                let authored = try authoredConfigurationValue(native, field: field, type: program.bindingTypes[parameter.binder]!)
                return "\(field): \(authored)"
            }.joined(separator: ", ")
            let selected = zip(properties, identifiers).filter { scenario.checks.contains($0.0.id) }
            let expectations = selected.map { property, identifier in
                ".\(identifier): .\((scenario.expectations[property.id] ?? .satisfied).rawValue)"
            }.joined(separator: ", ")
            let deadlock = scenario.checkDeadlock
                ? ".\((scenario.deadlockExpectation ?? .satisfied).rawValue)" : "nil"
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
                checking: ModelChecks(properties: [\(selected.map { ".\($0.1)" }.joined(separator: ", "))], checkDeadlock: \(scenario.checkDeadlock)),
                checkingMode: \(checkingMode),
                behavior: .\(scenario.behavior.rawValue),
                selectedSymmetry: \(symmetry),
                selectedFairnessProfile: \(scenario.fairnessProfileIndex.map(String.init) ?? "nil"),
                selectedFairnessProfileName: \(profileName),
                selectedView: \(scenario.view == nil ? "nil" : String(index)),
                selectedPostcondition: \(scenario.postcondition == nil ? "nil" : String(index)),
                postconditionName: \(scenario.postconditionName.map(String.init(reflecting:)) ?? "nil"),
                postconditionExpectation: \(scenario.postconditionExpectation.map { ".\($0.rawValue)" } ?? "nil"),
                expectations: [\(selected.isEmpty ? ":" : expectations)],
                deadlockExpectation: \(deadlock))
            """)
        }
        let arguments = hasConfiguration ? "configuration: configuration" : ""
        let hasRandomSubset = hasRandomSubsetInitializer
        let publicFields = try (model.supportsPublicActions ? model.api.variables : []).map { field in
            let name = program.layout.variables[field.id.ordinal].formalName
            let value = try formalValue(nativeStateValue(field.id, from: "state." + stateMemberNames[field.id]!), type: program.variableTypes[field.id]!)
            return ".init(token: SwiftTLA._nativeFormalProjectionToken(validating: \(String(reflecting: name)))!, value: \(value))"
        }.joined(separator: ",\n")
        let interactions = model.supportsPublicActions ? """
            let interactions: [Machine.Expect]
            private static func interactionProjection(_ state: Machine.State) throws -> SwiftTLA.TLAStateProjection {
                try SwiftTLA._nativeFormalProjection([\(publicFields)])
            }
            public func formalInteractions() throws -> [SwiftTLA.FormalPublicActionContract] {
                try interactions.map {
                    try $0._formalContract(state: Self.interactionProjection, call: Machine._formalCall(for:))
                }
            }
            public func checkPublicActions() throws -> [SwiftTLA.PublicActionResult] {
                interactions.map {
                    $0._check(make: { try Machine.makeMachine($0\(hasConfiguration ? ", configuration: configuration" : "")) },
                              send: { try $0.send($1) }, state: { $0.state })
                }
            }
        """ : ""
        let peerAPI: String
        if model.namespace {
            let expected = properties.isEmpty ? "[:]" : "Dictionary(uniqueKeysWithValues: selected.map { ($0, expectingViolations.contains($0) ? .violated : .satisfied) })"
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
            peerAPI = """
            \(viewNames.isEmpty ? "" : "public enum View: \(nativeIntType), Sendable { " + viewCases + " }")
            \(symmetries.isEmpty ? "" : "public enum Symmetry: \(nativeStringType), Sendable { " + symmetryCases + " }")
            \(profiles.isEmpty ? "" : "public enum Fairness: \(nativeStringType), CaseIterable, Sendable { " + profileCases + " }")
            fileprivate var isExternal = false
            public func externalRunParameters() throws -> SwiftTLA.TLAStateProjection? {
                guard isExternal else { return nil }
                return try \(hasConfiguration ? "configuration.formalParameters()" : "SwiftTLA._nativeFormalProjection([])")
            }
            public static func run(_ name: \(nativeStringType), label: \(nativeStringType)? = nil, \(hasConfiguration ? "configuration: Configuration, " : "")checking: Set<Property>,
                expectingViolations: Set<Property> = [], deadlock: SwiftTLA.ValidationExpectation? = .satisfied,
                checkingMode: SwiftTLA.ValidationCheckingMode = .exhaustive, behavior: SwiftTLA.ModelBehavior = .specification\(viewNames.isEmpty ? "" : ", view: View? = nil")\(symmetries.isEmpty ? "" : ", symmetry: Symmetry? = nil")\(profileParameter)\(model.supportsPublicActions ? ", expectations: [Machine.Expect] = []" : "")) -> Self {
                let selected = checking.union(expectingViolations)
                return Self(name: name, displayName: label ?? name, \(hasConfiguration ? "configuration: configuration," : "")
                    \(model.supportsPublicActions ? "interactions: expectations," : "")
                    checking: .init(properties: selected, checkDeadlock: deadlock != nil), checkingMode: checkingMode,
                    behavior: behavior, selectedSymmetry: \(symmetries.isEmpty ? "nil" : "symmetry?.rawValue"), selectedFairnessProfile: \(ordinal),
                    selectedFairnessProfileName: \(profile), selectedView: \(viewNames.isEmpty ? "nil" : "view?.rawValue"), selectedPostcondition: nil, postconditionName: nil,
                    postconditionExpectation: nil, expectations: \(expected),
                    deadlockExpectation: deadlock, isExternal: true)
            }
            """
        } else { peerAPI = "" }
        let registry = scenarios.isEmpty ? "" : """
        public static func validationScenarios() throws -> [ValidationScenario] {
            [\(scenarios.joined(separator: ",\n"))]
        }
        """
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
            public let checking: ModelChecks<Property>
            public let checkingMode: ValidationCheckingMode
            public let behavior: ModelBehavior
            public let selectedSymmetry: \(nativeStringType)?
            let selectedFairnessProfile: \(nativeIntType)?
            public let selectedFairnessProfileName: \(nativeStringType)?
            let selectedView: \(nativeIntType)?
            let selectedPostcondition: \(nativeIntType)?
            public let postconditionName: \(nativeStringType)?
            public let postconditionExpectation: ValidationExpectation?
            public let expectations: [Property: ValidationExpectation]
            public let deadlockExpectation: ValidationExpectation?
            \(peerAPI)
            public var selectedViewOperator: \(nativeStringType)? { selectedView.map { "__SwiftTLAView" + \(nativeStringType)($0) } }
            public var usesView: \(nativeBoolType) { selectedView != nil }

            public func postconditionSatisfied(after summary: MachineValidationSummary<Property>) throws -> \(nativeBoolType)? {
                guard case .exhausted = summary.completion else { return nil }
                switch selectedPostcondition {
                \(postconditionCases.joined(separator: "\n"))
                case nil: return nil
                default: throw ExplorationError.configurationMismatch
                }
            }

            public func initialOutcomes() throws -> SwiftTLA.InitialEvaluationOutcomes<Machine> {
                \(hasRandomSubset ? "if case .simulation = checkingMode { return try .init(states: \(model.machineTypeName).sampledInitialMachines(\(arguments)), failures: []) }" : "")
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
        if program.requiresSourceDefaultDeadlockOutput && viewRuns.isEmpty && !hasRandomSubset {
            try verifyOrderedIntValidationOutput(declarations, model: model, arguments: arguments)
        }
        return declarations
    }
}

func verifyOrderedIntValidationOutput(_ declarations: [DeclSyntax], model: MacroCompilation,
                                      arguments: String) throws {
    let modelName = model.machineTypeName
    func mismatch() -> CompilationDiagnostic {
        CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
            path: "native.validation.initialOutcome",
            expected: "the ordered Int initial outcomes and failures reach the shared checker",
            actual: "the generated validation scenario changes or discards an initial outcome",
            nextSafeAction: "Report this generated validation translation failure.")
    }
    let structures = declarations.compactMap { $0.as(StructDeclSyntax.self) }
        .filter { $0.name.text == "ValidationScenario" }
    guard structures.count == 1, let members = structures.first?.memberBlock.members else {
        throw mismatch()
    }
    func actual(_ name: String, firstParameter: String? = nil) -> FunctionDeclSyntax? {
        members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }.first {
            $0.name.text == name && $0.signature.parameterClause.parameters.first?.firstName.text == firstParameter
        }
    }
    func matches(_ declaration: FunctionDeclSyntax?, expected source: String) -> Bool {
        guard let expected = Parser.parse(source: source).statements.first?.item.as(FunctionDeclSyntax.self),
              let declaration else { return false }
        return Array(declaration.tokens(viewMode: .sourceAccurate)).map(\.text)
            == Array(expected.tokens(viewMode: .sourceAccurate)).map(\.text)
    }
    guard matches(actual("initialOutcomes"), expected: """
        public func initialOutcomes() throws -> SwiftTLA.InitialEvaluationOutcomes<Machine> {
            return try \(modelName).initialOutcomes(\(arguments))
        }
        """), matches(actual("runValidation", firstParameter: "initialOutcomes"), expected: """
        public func runValidation(initialOutcomes: SwiftTLA.InitialEvaluationOutcomes<Machine>, maximumStates: \(nativeIntType),
            checking: ModelChecks<Property>, stopOnViolation: \(nativeBoolType), stopOnReachability: \(nativeBoolType),
            fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] = [],
            emit: (MachineValidationEvent<Machine>) throws -> Void) throws -> MachineValidationSummary<Property> {
            switch selectedView {
            case nil:
                return try MachineValidator.run(initialOutcomes: initialOutcomes, maximumStates: maximumStates,
                    checking: checking, stopOnViolation: stopOnViolation,
                    stopOnReachability: stopOnReachability, fairness: fairness, emit: emit)
            default: throw ExplorationError.configurationMismatch
            }
        }
        """) else { throw mismatch() }

    func selectionMismatch() -> CompilationDiagnostic {
        CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
            path: "native.validation.checkingSelection",
            expected: "the compiled scenario's selected properties and deadlock setting in both output routes",
            actual: "the generated scenario changes a check selection or its formal projection",
            nextSafeAction: "Report this generated validation translation failure.")
    }
    let constructors = declarations.compactMap { $0.as(FunctionDeclSyntax.self) }
        .filter { $0.name.text == "validationScenarios" }
    if model.program.behavior.validationScenarios.isEmpty {
        guard constructors.isEmpty else { throw selectionMismatch() }
        return
    }
    guard constructors.count == 1, let body = constructors.first?.body,
          body.statements.count == 1, let statement = body.statements.first,
          let values = (statement.item.as(ExprSyntax.self)
              ?? statement.item.as(ReturnStmtSyntax.self)?.expression)?.as(ArrayExprSyntax.self),
          values.elements.count == model.program.behavior.validationScenarios.count else {
        throw selectionMismatch()
    }
    let properties = model.program.layout.properties
    let identifiers = GeneratedMachineAPI.generatedIdentifiers(
        properties.map { $0.declaration.name }, fallback: "property").map {
            $0.hasPrefix("`") ? String($0.dropFirst().dropLast()) : $0
        }
    let names = Dictionary(uniqueKeysWithValues: zip(properties.map(\.id), identifiers))
    for (element, scenario) in zip(values.elements, model.program.behavior.validationScenarios) {
        guard let constructor = element.expression.as(FunctionCallExprSyntax.self),
              constructor.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "ValidationScenario"
        else { throw selectionMismatch() }
        let interactionSelections: [LabeledExprSyntax] = constructor.arguments.filter { $0.label?.text == "interactions" }
        if model.supportsPublicActions {
            let expected = try publicActionSelection(scenario.publicActionNames, in: model)
            let expectedTokens = Parser.parse(source: expected).statements.tokens(viewMode: .sourceAccurate).map(\.text)
            guard interactionSelections.count == 1, let value = interactionSelections.first?.expression,
                  value.tokens(viewMode: .sourceAccurate).map(\.text) == expectedTokens else { throw selectionMismatch() }
        } else if !interactionSelections.isEmpty { throw selectionMismatch() }
        let selections: [LabeledExprSyntax] = constructor.arguments.filter { $0.label?.text == "checking" }
        guard selections.count == 1,
              let call = selections.first?.expression.as(FunctionCallExprSyntax.self),
              call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "ModelChecks",
              call.arguments.count == 2,
              let propertyList = call.arguments.first(where: { $0.label?.text == "properties" })?
                .expression.as(ArrayExprSyntax.self),
              let deadlock = call.arguments.first(where: { $0.label?.text == "checkDeadlock" })?
                .expression.as(BooleanLiteralExprSyntax.self),
              deadlock.literal.text == (scenario.checkDeadlock ? "true" : "false") else {
            throw selectionMismatch()
        }
        var selected: Set<String> = []
        for property in propertyList.elements {
            guard let member = property.expression.as(MemberAccessExprSyntax.self), member.base == nil else {
                throw selectionMismatch()
            }
            selected.insert(member.declName.baseName.sourceIdentifierName)
        }
        var expected: Set<String> = []
        for property in scenario.checks {
            guard let name = names[property] else { throw selectionMismatch() }
            expected.insert(name)
        }
        guard selected == expected else { throw selectionMismatch() }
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
