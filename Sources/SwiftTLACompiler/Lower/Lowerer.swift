import SwiftTLA
private enum StateLoweringTask {
    case expression(StateExpr, path: String, scope: BindingScope)
    case build(
        childCount: Int,
        path: String,
        ([LoweredStateExpression]) throws -> LoweredStateExpression
    )
}

private struct LoweredStateExpression {
    let expression: IRExpr
    let operatorReferences: Set<OperatorID>
    let bindingReferences: Set<BinderID>
    let declarations: [CompiledOperatorDefinition]

    init(expression: IRExpr, operatorReferences: Set<OperatorID>, bindingReferences: Set<BinderID> = [], declarations: [CompiledOperatorDefinition] = []) {
        self.expression = expression
        self.operatorReferences = operatorReferences
        self.bindingReferences = bindingReferences
        self.declarations = declarations
    }
}

private enum ActionLoweringTask {
    case expression(ActionExpr, path: String, scope: BindingScope, arm: Int?)
    case build(
        childCount: Int,
        path: String,
        ([IRAction]) throws -> IRAction
    )
}

private struct BindingScope {
    private(set) var values: [String: BinderID] = [:]
    /// Every binder around this position. An inner binder can reuse a name, and `values` then omits the outer one.
    private(set) var enclosingBindings: Set<BinderID> = []
    var operators: [String: OperatorID] = [:]
    var allowsNextState = false

    mutating func bind(_ name: String, to binder: BinderID) {
        values[name] = binder
        enclosingBindings.insert(binder)
    }
}

private enum FormalOperatorLoweringPlan {
    case reference(OperatorID, arity: Int)
    case lambda(OperatorID, [BinderID], enclosingBindings: Set<BinderID>)
}

private enum FormalArgumentLoweringPlan {
    case value
    case `operator`(FormalOperatorLoweringPlan)
}

private struct FormalArgumentBindingPlan {
    let lowering: FormalArgumentLoweringPlan
    let bodyScope: BindingScope?
    let operatorReferences: Set<OperatorID>
}

struct Lowerer {
    let closure: ModuleLinker
    let layout: DeclTable
    private let spec: TLASpec
    private let actionDeclarations: SourceActionDeclarations
    private let constants: [ConstantDecl]
    private let formalParameters: Set<String>
    private let incomingModuleParameters: [FormalModuleReplacement]
    private let authoredAlgorithm: AlgorithmModel?
    private let terminationProperty: NamedTemporal?
    private let reservedRenderedNames: Set<String>
    private let rootOperators: [String: OperatorID]
    private let importedOperatorIDs: Set<OperatorID>
    private var operatorArities: [OperatorID: Int]
    private var nextBinderOrdinal = 0
    private var nextOperatorOrdinal: Int
    private var binderNames: [BinderID: String] = [:]
    private var knownBinderNames: Set<String> = []
    private var operatorNames: [OperatorID: String]
    private var boundedLocalOperators: Set<OperatorID> = []
    private(set) var operators = CompiledOperators()
    private(set) var modelValueNames: Set<String> = []
    private(set) var requiredStandardModules: Set<StandardModule> = []
    /// The literal each closed initial value folded to, by variable name.
    private(set) var foldedInitializations: [String: TLAValue] = [:]

    init(
        spec: TLASpec,
        closure: ModuleLinker,
        layout: DeclTable,
        incomingModuleParameters: [FormalModuleReplacement] = [],
        importedOperatorNames: [String: String] = [:]
    ) {
        self.closure = closure
        self.layout = layout
        self.spec = spec
        actionDeclarations = SourceActionDeclarations(spec.actions, controlLocations: layout.controlLocations)
        nextBinderOrdinal = layout.parameters.count
        binderNames = Dictionary(uniqueKeysWithValues: layout.parameters.map { ($0.binder, $0.reference.tlaName ?? $0.reference.name) })
        knownBinderNames = Set(layout.parameters.map { $0.reference.name })
        constants = spec.constants
        formalParameters = Set(spec.formalParameters.map(\.name))
        self.incomingModuleParameters = incomingModuleParameters
        authoredAlgorithm = spec.sourceAlgorithms.first?.model
        terminationProperty = spec.temporalProperties.first { $0.name == "Termination" }
        var renderedNames = spec.renderedDeclarationNames()
        renderedNames.formUnion(spec.symmetrySets.map { "Symm\($0.variableName)" })
        renderedNames.formUnion(incomingModuleParameters.map(\.operatorName))
        reservedRenderedNames = renderedNames
        var signatures: [(String, Int)] = spec.formalOperatorDefinitions.map { ($0.name, $0.parameters.count) }
        signatures += spec.recursiveFuncs.map { ($0.name, $0.params.count) }
        signatures += closure.linkedOperators.formalOperatorDefinitions.map { ($0.name, $0.parameters.count) }
        signatures += closure.linkedOperators.recursiveFunctions.map { ($0.name, $0.params.count) }
        var operators: [String: OperatorID] = [:]
        var arities: [OperatorID: Int] = [:]
        for (name, arity) in signatures where operators[name] == nil {
            let id = OperatorID(ordinal: operators.count)
            operators[name] = id
            arities[id] = arity
        }
        operatorArities = arities
        rootOperators = operators
        importedOperatorIDs = Set(importedOperatorNames.keys.compactMap { operators[$0] })
        operatorNames = Dictionary(uniqueKeysWithValues: operators.map {
            ($0.value, importedOperatorNames[$0.key] ?? $0.key)
        })
        nextOperatorOrdinal = operators.count
    }

    func bindings(reserving importedNames: Set<String>, operatorReservations: Set<String>,
        avoiding moduleDeclarations: Set<String>, aliasingModelValues: Set<String>) -> CompiledBindingTable {
        var names = binderNames
        var operations = operatorNames
        var unavailable = reservedRenderedNames.union(modelValueNames).union(importedNames)
            .union(binderNames.values).union(operatorNames.values)
            .union(operatorReservations)
            .union(moduleDeclarations)
        let importedDeclarations = importedNames.union(importedOperatorIDs.compactMap { operatorNames[$0] })
        let reservedOperators = operatorReservations.union(importedDeclarations).union(modelValueNames)
        for (operation, name) in operatorNames.sorted(by: { $0.key.ordinal < $1.key.ordinal })
            where !importedOperatorIDs.contains(operation) {
            let preferred = tlaDeclarationStem(isTLADeclarationName(name) ? name : "_\(name)")
            guard reservedOperators.contains(name) || preferred != name else { continue }
            let renamed = StateExpr.freshBoundName(preferred, avoiding: unavailable)
            operations[operation] = renamed
            unavailable.insert(renamed)
        }
        let parameterIDs = Set(layout.parameters.map(\.binder))
        let exactParameters = Set(layout.parameters.filter { $0.reference.tlaName != nil }.map(\.binder))
        for (binder, name) in binderNames.sorted(by: { $0.key.ordinal < $1.key.ordinal })
            where (modelValueNames.contains(name) && !(exactParameters.contains(binder) && aliasingModelValues.contains(name)))
                || importedDeclarations.contains(name)
                || (parameterIDs.contains(binder)
                    && (reservedRenderedNames.contains(name) || operatorReservations.contains(name)
                        || tlaDeclarationStem(name) != name)) {
            let preferred = parameterIDs.contains(binder) ? tlaDeclarationStem(name) : name
            let renamed = StateExpr.freshBoundName(preferred, avoiding: unavailable)
            names[binder] = renamed
            unavailable.insert(renamed)
        }
        return .init(operatorNames: operations, binders: names, sourceOperators: rootOperators)
    }

    private var rootScope: BindingScope {
        .init(operators: rootOperators)
    }

    mutating func lower() throws -> CompiledSemantics {
        guard spec.checkingRegisters.allSatisfy({ !$0.reference.name.isEmpty }),
              Set(spec.checkingRegisters.map(\.reference)).count == spec.checkingRegisters.count,
              Set(spec.checkingRegisters.map { $0.reference.name }).count == spec.checkingRegisters.count else {
            throw CompilationDiagnostic(code: .unknownReference, stage: .binding, path: "checkingRegisters",
                expected: "distinct register declarations and nonempty source names",
                actual: "duplicate or unnamed register declaration",
                nextSafeAction: "Give every checking register a distinct, nonempty name.")
        }
        var checkingRegisterInitializations: [CheckingRegisterID: IRExpr] = [:]
        if !spec.checkingRegisters.isEmpty { requiredStandardModules.insert(.tlc) }
        for (declaration, register) in zip(spec.checkingRegisters, layout.checkingRegisters) {
            checkingRegisterInitializations[register.id] = try lower(declaration.initial,
                at: "checkingRegisters.\(declaration.reference.name).initial", scope: rootScope)
        }
        guard spec.parameters.allSatisfy({ !$0.reference.name.isEmpty }),
              Set(spec.parameters.map(\.reference)).count == spec.parameters.count,
              Set(spec.parameters.map { $0.reference.name }).count == spec.parameters.count else {
            throw CompilationDiagnostic(code: .unknownReference, stage: .binding, path: "parameters",
                expected: "distinct parameter declarations and nonempty source names", actual: "duplicate or unnamed parameter declaration",
                nextSafeAction: "Give each configuration let property a distinct name on the model struct.")
        }
        var parameterDomains: [BinderID: IRExpr] = [:]
        for (declaration, parameter) in zip(spec.parameters, layout.parameters) {
            parameterDomains[parameter.binder] = try lower(declaration.domain,
                at: "parameters.\(declaration.reference.name).domain", scope: rootScope)
        }
        for constant in spec.constants {
            if let issue = constant.sourceIssue {
                throw issue.compilationDiagnostic(stage: .lowering, path: "constants.\(constant.name)")
            }
            try validateValue(constant.value, at: "constants.\(constant.name)")
        }
        guard spec.variables.count == layout.variables.count,
              spec.invariants.count + spec.reachabilityProperties.count == layout.stateProperties.count,
              spec.temporalProperties.count == layout.temporalProperties.count
        else {
            throw CompilationDiagnostic(
                code: .compilationIdentityMismatch,
                stage: .lowering,
                path: "layout.declarations",
                expected: "layout counts matching variables \(spec.variables.count),"
                    + " state properties \(spec.invariants.count + spec.reachabilityProperties.count),"
                    + " and temporal properties \(spec.temporalProperties.count)",
                actual: "variables \(layout.variables.count),"
                    + " state properties \(layout.stateProperties.count),"
                    + " and temporal properties \(layout.temporalProperties.count)",
                nextSafeAction: "Compile the model again from its current source."
            )
        }
        var initializations: [VariableID: CompiledVariableInitialization] = [:]
        for (declaration, variableLayout) in zip(spec.variables, layout.variables) {
            let path = "variables.\(declaration.name)"
            var initialization = declaration.initialization
            if case .closed(let expression) = initialization {
                let value = try closedValue(expression, at: "\(path).initialization")
                foldedInitializations[declaration.name] = value
                initialization = .value(value)
            }
            if case .value(let value) = initialization {
                try validateValue(value, at: "\(path).initialization")
            }
            let lowered = try lower(
                initialization,
                at: "\(path).initialization",
                scope: rootScope
            )
            initializations[variableLayout.id] = lowered
        }
        let definitions = try actionDeclarations.entries.map { try lower($0) }
        let actions = try actionDeclarations.resolve(definitions)
        let statePropertyBodies = try zip(spec.invariants + spec.reachabilityProperties, layout.stateProperties).map {
            (
                id: $0.1.id,
                name: $0.0.name,
                body: try lower($0.0.body,
                    at: "\($0.1.declaration.kind == .invariant ? "invariants" : "reachabilityProperties").\($0.0.name).body", scope: rootScope)
            )
        }
        guard spec.initialInvariantSelections.count <= 1 else {
            throw CompilationDiagnostic(code: .duplicateInvariant, stage: .binding,
                path: "initialStates", expected: "one selected invariant",
                actual: "\(spec.initialInvariantSelections.count) selections",
                nextSafeAction: "Mark one @Invariant property on the model with @Initial.")
        }
        let initialInvariant: PropertyID?
        if let selected = spec.initialInvariantSelections.first {
            guard let index = spec.invariants.firstIndex(where: { $0.reference == selected }) else {
                throw CompilationDiagnostic(code: .unknownReference, stage: .binding,
                    path: "initialStates", expected: "a declared invariant in this model",
                    actual: "an undeclared or foreign invariant handle",
                    nextSafeAction: "Mark an @Invariant declared on this model with @Initial.")
            }
            initialInvariant = layout.stateProperties[index].id
        } else {
            initialInvariant = nil
        }
        let temporalBodies = try zip(spec.temporalProperties, layout.temporalProperties).map { property, declaration in
            var scope = rootScope
            let path = "temporalProperties.\(property.name)"
            let bindings = try lowerBindings(property.bindings, at: path, scope: &scope)
            return CompiledTemporal<IRExpr>(id: declaration.id, name: property.name,
                expression: try lower(property.expr, at: path, scope: scope), bindings: bindings)
        }
        let fairness = try spec.fairness.enumerated().map { offset, condition in
            try lower(condition, actions: actions, at: "fairness[\(offset)]")
        }
        let formalOperators = try lowerFormalDefinitions(spec.formalOperatorDefinitions, scope: rootScope)
        let recursiveFunctions: [CompiledOperatorDefinition] = try spec.recursiveFuncs.map { function in
            let path = "recursiveFunctions.\(function.name)"
            guard let id = rootScope.operators[function.name] else { throw diagnostic(path: path) }
            let scope = try bind(function.params, at: "\(path).parameters", scope: rootScope)
            return CompiledOperatorDefinition(
                id: id,
                parameters: try function.params.map { .value(try bound($0, in: scope, at: "\(path).parameters")) },
                domain: nil,
                body: try lower(function.body, at: "\(path).body", scope: scope),
                isRecursive: true, capturedBindings: [], enclosingBindings: [], referencedOperators: []
            )
        }
        let formalModuleReplacements = try spec.importConfigurations.flatMap { configuration in
            try configuration.replacements.map { replacement in
                CompiledFormalModuleReplacement(
                    moduleName: configuration.moduleName,
                    operatorName: replacement.operatorName,
                    definitionName: replacement.definitionName,
                    expression: try lower(
                        replacement.expression,
                        at: "importConfigurations.\(configuration.moduleName).\(replacement.operatorName)",
                        scope: rootScope
                    )
                )
            }
        }
        let moduleInstances = try spec.moduleInstances.enumerated().map { offset, instance in
            guard let id = layout.moduleInstanceID(named: instance.name) else {
                throw diagnostic(path: "moduleInstances[\(offset)].declaration")
            }
            let arguments = try spec.instanceArguments(for: instance).enumerated().map { argumentOffset, argument in
                CompiledModuleArgument(
                    parameter: argument.parameter,
                    value: try lower(
                        argument.value,
                        at: "moduleInstances[\(offset)].arguments[\(argumentOffset)]",
                        scope: rootScope
                    )
                )
            }
            return CompiledModuleInstance(id: id, arguments: arguments)
        }
        let localFormalNames = Set(spec.formalOperatorDefinitions.map(\.name))
        let linkedFormalOperators = try closure.linkedOperators.formalOperatorDefinitions
            .filter { !localFormalNames.contains($0.name) }
            .map { definition in
                let path = "linkedFormalOperators.\(definition.name)"
                if let issue = definition.sourceIssue {
                    throw issue.compilationDiagnostic(stage: .binding, path: path)
                }
                guard let id = rootScope.operators[definition.name] else { throw diagnostic(path: path) }
                let scope = try bind(definition.parameters, at: "\(path).parameters", scope: rootScope)
                return CompiledOperatorDefinition(
                    id: id,
                    parameters: try compiledParameters(definition.parameters, scope: scope, at: "\(path).parameters"),
                    domain: nil,
                    body: try lower(definition.body, at: "\(path).body", scope: scope),
                    isRecursive: false, capturedBindings: [], enclosingBindings: [], referencedOperators: [],
                    declaredResultType: definition.declaredResultType,
                    evaluatesArgumentsEagerly: definition.evaluatesArgumentsEagerly
                )
            }
        let localRecursiveNames = Set(spec.recursiveFuncs.map(\.name))
        let linkedRecursiveFunctions = try closure.linkedOperators.recursiveFunctions
            .filter { !localRecursiveNames.contains($0.name) }
            .map { function in
                let path = "linkedRecursiveFunctions.\(function.name)"
                guard let id = rootScope.operators[function.name] else { throw diagnostic(path: path) }
                let scope = try bind(function.params, at: "\(path).parameters", scope: rootScope)
                return CompiledOperatorDefinition(
                    id: id,
                    parameters: try function.params.map { .value(try bound($0, in: scope, at: "\(path).parameters")) },
                    domain: nil,
                    body: try lower(function.body, at: "\(path).body", scope: scope),
                    isRecursive: true, capturedBindings: [], enclosingBindings: [], referencedOperators: []
                )
            }
        let allFormalOperators = formalOperators + linkedFormalOperators
        let allRecursiveFunctions = recursiveFunctions + linkedRecursiveFunctions
        for function in allFormalOperators + allRecursiveFunctions {
            operators.register(function)
        }
        operators.formalDefinitionIDs = allFormalOperators.map(\.id)
        operators.recursiveFunctionIDs = allRecursiveFunctions.map(\.id)
        func conjoin(_ expressions: [IRExpr]) -> IRExpr? {
            expressions.reduce(nil) { partial, expression in
                partial.map { .init(operation: .and, children: [$0, expression]) } ?? expression
            }
        }
        func lowerClause(_ clause: ModelPredicateClause, at path: String) throws -> IRExpr {
            do { return try lower(clause.expression, at: path, scope: rootScope) }
            catch var diagnostic as CompilationDiagnostic {
                if diagnostic.sourceOffset == nil { diagnostic.sourceOffset = clause.sourceOffset }
                throw diagnostic
            }
        }
        let assumptionClauses = try spec.assumptions.enumerated().map { index, clause in
            let expression = try lowerClause(clause, at: "assume[\(index)]")
            let requirements = expression.stateRequirements(operators: operators)
            guard requirements.variables.isEmpty && !requirements.requiresCompleteState else {
                var diagnostic = CompilationDiagnostic(
                    code: .stateDependentAssumption,
                    stage: .lowering,
                    path: "assume[\(index)]",
                    expected: "a state-independent module assumption",
                    actual: requirements.requiresCompleteState
                        ? "an assumption that evaluates action enabledness"
                        : "an assumption that reads model state",
                    nextSafeAction: "Express state rules as invariants or temporal properties."
                )
                diagnostic.sourceOffset = clause.sourceOffset
                throw diagnostic
            }
            return expression
        }
        let assume = conjoin(assumptionClauses)
        let orderedInitializations = try orderedInitializations(
            initializations,
            operators: operators
        )
        let enabledActions = try orderedEnabledActions(actions, operators: operators)
        func predicate(_ expression: IRExpr) -> CompiledStateQuery {
            .init(expression: expression, operators: operators,
                actionDependencies: enabledActions.dependencies)
        }
        let compiledFairness: [CompiledFairnessCondition] = fairness.map { condition in
            .init(scope: condition.scope, isStrong: condition.isStrong, projection: condition.projection,
                preserved: condition.preserved, enabledActions: [condition.projection, condition.preserved]
                    .compactMap { $0 }.reduce(into: Set<ActionID>()) { $0.formUnion(predicate($1).enabledActions) })
        }
        let fairnessProfiles = try lowerFairnessProfiles(spec.fairnessProfiles, base: compiledFairness)
        let stateProperties = statePropertyBodies.map { property in
            CompiledStatePredicate(id: property.id, name: property.name, predicate: predicate(property.body))
        }
        let temporalProperties = try temporalBodies.map { property in
            for binding in property.bindings {
                let requirements = binding.domain.stateRequirements(operators: operators)
                guard requirements.variables.isEmpty && !requirements.requiresCompleteState else {
                    throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .binding,
                        path: "temporalProperties.\(property.name).bindings.\(binding.sourceName)",
                        expected: "a state-independent temporal domain", actual: "a domain that reads state or enabledness",
                        nextSafeAction: "Use a constant or configured population for a temporal quantifier.")
                }
            }
            return property.map(predicate)
        }
        let constraintClauses = try spec.constraints.enumerated().map { index, clause in
            try lowerClause(clause, at: "constraint[\(index)]")
        }
        let constraint = conjoin(constraintClauses).map {
            let query = predicate($0)
            return CompiledStateQuery(expression: query.expression, enabledActions: query.enabledActions,
                clauseSourceOffsets: spec.constraints.map(\.sourceOffset))
        }
        var transitionScope = rootScope
        transitionScope.allowsNextState = true
        let actionConstraintClauses = try spec.actionConstraints.enumerated().map { index, clause in
            do { return try lower(clause.expression, at: "actionConstraint[\(index)]", scope: transitionScope) }
            catch var diagnostic as CompilationDiagnostic {
                if diagnostic.sourceOffset == nil { diagnostic.sourceOffset = clause.sourceOffset }
                throw diagnostic
            }
        }
        let actionConstraint = conjoin(actionConstraintClauses).map {
            let query = predicate($0)
            return CompiledStateQuery(expression: query.expression, enabledActions: query.enabledActions,
                clauseSourceOffsets: spec.actionConstraints.map(\.sourceOffset))
        }
        let scenarios = try lowerValidationScenarios(spec)
        let postconditionNames = spec.namedPostconditions.map(\.name)
        let swiftPostconditionNames = spec.namedPostconditions.map(\.swiftName)
        let occupiedPostconditions = Set(scenarios.compactMap { $0.postcondition?.name })
        guard Set(swiftPostconditionNames).count == swiftPostconditionNames.count,
              Set(postconditionNames).count == postconditionNames.count,
              occupiedPostconditions.isDisjoint(with: postconditionNames) else {
            throw CompilationDiagnostic(code: .invalidFormalDeclaration, stage: .binding, path: "postconditions",
                expected: "unique postcondition method and operator names", actual: "a repeated name",
                nextSafeAction: "Give each postcondition its own method and formal name.")
        }
        let namedPostconditions = try spec.namedPostconditions.map { postcondition in
            let expression = try lower(postcondition.expression, at: "postconditions.\(postcondition.name)", scope: rootScope)
            return CompiledNamedPostcondition(swiftName: postcondition.swiftName, name: postcondition.name, expression: expression)
        }
        let viewNames = spec.stateViews.map(\.name)
        guard Set(viewNames).count == viewNames.count, viewNames.allSatisfy({ !$0.isEmpty }) else {
            throw CompilationDiagnostic(code: .unknownReference, stage: .binding, path: "views",
                expected: "unique nonempty view names", actual: "unnamed or repeated state view",
                nextSafeAction: "Give each StateView its own name.")
        }
        let namedViews = try spec.stateViews.map { ($0.name, try lower($0.expression, at: "views.\($0.name)", scope: rootScope)) }
        for replacement in formalModuleReplacements {
            let requirements = replacement.expression.stateRequirements(operators: operators)
            guard requirements.variables.isEmpty && !requirements.requiresCompleteState else {
                throw CompilationDiagnostic(
                    code: .stateDependentFormalModuleReplacement,
                    stage: .binding,
                    path: "importConfigurations.\(replacement.moduleName).\(replacement.operatorName)",
                    expected: "a state-independent module configuration",
                    actual: "a replacement that reads model state",
                    nextSafeAction: "Use model parameters or constants for the imported module configuration."
                )
            }
        }
        return CompiledSemantics(
            behavior: .init(
                checkDeadlock: spec.checkDeadlock,
                parameterDomains: parameterDomains,
                checkingRegisterInitializations: checkingRegisterInitializations,
                namedViews: namedViews, namedPostconditions: namedPostconditions, validationScenarios: scenarios,
                initializations: orderedInitializations,
                initialInvariant: initialInvariant,
                actions: actions,
                enabledActionIndices: enabledActions.indices,
                enabledActionDependencies: enabledActions.dependencies,
                invariants: Array(stateProperties.prefix(spec.invariants.count)),
                reachabilityProperties: Array(stateProperties.dropFirst(spec.invariants.count)),
                temporalProperties: temporalProperties,
                fairness: compiledFairness,
                fairnessProfiles: fairnessProfiles,
                constraint: constraint,
                actionConstraint: actionConstraint,
                assume: assume.map { .init(expression: $0, enabledActions: [],
                    clauseSourceOffsets: spec.assumptions.map(\.sourceOffset)) }),
            operators: operators,
            formalModuleReplacements: formalModuleReplacements,
            moduleInstances: moduleInstances
        )
    }

    private mutating func lowerValidationScenarios(_ spec: TLASpec) throws -> [CompiledValidationScenario] {
        func invalid(_ name: String, _ actual: String) -> CompilationDiagnostic {
            .init(code: .unknownReference, stage: .binding, path: "validation.\(name)",
                expected: "complete, unique model-owned bindings and property expectations", actual: actual,
                nextSafeAction: "Bind every parameter once and reference only properties registered in this model.")
        }
        let names = spec.validationScenarios.map(\.name)
        guard names.allSatisfy({ !$0.isEmpty }), Set(names).count == names.count else {
            throw invalid("declarations", "duplicate or empty scenario name")
        }
        let actionNames = spec.publicActionDeclarations.map(\.reference.name)
        guard actionNames.allSatisfy({ !$0.isEmpty }), Set(actionNames).count == actionNames.count else {
            throw invalid("declarations", "duplicate or empty public action expectation name")
        }
        let profileNames = spec.fairnessProfiles.map(\.name)
        guard profileNames.allSatisfy({ !$0.isEmpty }), Set(profileNames).count == profileNames.count else {
            throw invalid("fairness", "duplicate or empty fairness profile name")
        }
        let parameters = Set(spec.parameters.map(\.reference))
        let properties = layout.properties
        let propertyReferences = properties.compactMap(\.reference)
        guard Set(propertyReferences).count == propertyReferences.count else {
            throw invalid("declarations", "duplicate property registration")
        }
        var scenarios: [CompiledValidationScenario] = []
        for (scenarioIndex, scenario) in spec.validationScenarios.enumerated() {
            guard scenario.propertySelections.count <= 1, scenario.deadlockSelections.count <= 1,
                  scenario.behaviorSelections.count <= 1,
                  scenario.fairnessProfileSelections.count <= 1,
                  scenario.checkingModeSelections.count <= 1,
                  scenario.symmetrySelections.count <= 1,
                  scenario.viewSelections.count <= 1,
                  scenario.postconditionSelections.count <= 1 else {
                throw invalid(scenario.name, "duplicate check selection")
            }
            let postconditionName = scenario.postconditionSelections.first?.name
                ?? "__SwiftTLAPostcondition\(scenarioIndex)"
            if scenario.postconditionSelections.first != nil,
               postconditionName.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) == nil {
                throw invalid(scenario.name, "postcondition name must be a TLA identifier")
            }
            if let mode = scenario.checkingModeSelections.first,
               case .simulation(let traces, let maximumDepth) = mode,
               (traces <= 0 || maximumDepth <= 0) {
                throw invalid(scenario.name, "simulation traces and maximumDepth must be positive")
            }
            let fairnessProfileIndex = try scenario.fairnessProfileSelections.first.map { selected in
                guard let index = spec.fairnessProfiles.firstIndex(where: { $0.reference == selected }) else {
                    throw invalid(scenario.name, "foreign or unregistered fairness profile")
                }
                guard scenario.behaviorSelections.first != .initialAndNext else {
                    throw CompilationDiagnostic(code: .unsupportedFairnessProfile, stage: .validation,
                        path: "validation.\(scenario.name).fairness",
                        expected: "specification behavior for a selected fairness profile",
                        actual: "initialAndNext",
                        nextSafeAction: "Remove the profile or use specification behavior.")
                }
                return index
            }
            let selectedSymmetry: SymmetrySet?
            if let reference = scenario.symmetrySelections.first {
                guard let symmetry = spec.symmetrySets.first(where: { $0.reference == reference }) else {
                    throw invalid(scenario.name, "foreign or unregistered symmetry selection")
                }
                selectedSymmetry = symmetry
            } else {
                selectedSymmetry = nil
            }
            let interactions = scenario.publicActionSelections
            guard Set(interactions).count == interactions.count,
                  Set(interactions).isSubset(of: Set(spec.publicActionDeclarations.map(\.reference))) else {
                throw invalid(scenario.name, "duplicate or foreign public action expectation")
            }
            let selectedReferences = scenario.propertySelections.first
            if let selectedReferences {
                guard Set(selectedReferences).count == selectedReferences.count,
                      Set(selectedReferences).isSubset(of: Set(propertyReferences)) else {
                    throw invalid(scenario.name, "duplicate or foreign selected property")
                }
            }
            let checks = Set(properties.filter { property in
                selectedReferences.map { selected in property.reference.map(selected.contains) ?? false } ?? true
            }.map(\.id))
            if let mode = scenario.checkingModeSelections.first, case .simulation = mode {
                let unsupported = properties.filter {
                    checks.contains($0.id) && $0.declaration.kind != .invariant
                        && $0.declaration.kind != .temporalProperty
                }.map(\.declaration.name)
                guard unsupported.isEmpty else {
                    throw invalid(scenario.name, "simulation cannot sample selected checks: \(unsupported.sorted().joined(separator: ", "))")
                }
                guard scenario.expectations.allSatisfy({ $0.expected == .violated }),
                      scenario.deadlockExpectations.allSatisfy({ $0 == .violated }) else {
                    throw invalid(scenario.name, "simulation cannot establish a satisfied expectation")
                }
            }
            if selectedSymmetry != nil {
                let stepRefinements = Set(spec.generatedRefinements.filter { $0.behavior == .initialAndNext }.map(\.name))
                let unsupported = properties.filter {
                    checks.contains($0.id) && ($0.declaration.kind == .temporalProperty
                        || ($0.declaration.kind == .refinement && !stepRefinements.contains($0.declaration.name)))
                }.map(\.declaration.name)
                guard unsupported.isEmpty else {
                    throw CompilationDiagnostic(code: .unsupportedSymmetryReduction, stage: .validation,
                        path: "validation.\(scenario.name).symmetry", expected: "safety-only selected checks",
                        actual: unsupported.sorted().joined(separator: ", "),
                        nextSafeAction: "Remove the symmetry selection or run temporal and refinement checks unreduced.")
                }
            }
            let checkDeadlock = scenario.deadlockSelections.first ?? spec.checkDeadlock
            let references = scenario.bindings.map(\.parameter)
            guard Set(references) == parameters, references.count == parameters.count else {
                throw invalid(scenario.name, "missing, duplicate, or foreign parameter binding")
            }
            let expectedProperties = scenario.expectations.map(\.property)
            guard Set(expectedProperties).count == expectedProperties.count,
                  Set(expectedProperties).isSubset(of: Set(selectedReferences ?? propertyReferences)),
                  scenario.deadlockExpectations.count <= 1,
                  scenario.deadlockExpectations.isEmpty || checkDeadlock else {
                throw invalid(scenario.name, "duplicate, unregistered, or disabled check expectation")
            }
            var bindings: [BinderID: IRExpr] = [:]
            for binding in scenario.bindings {
                guard let parameter = layout.parameters.first(where: { $0.reference == binding.parameter }) else {
                    throw invalid(scenario.name, "foreign parameter binding")
                }
                let value = try lower(binding.value, at: "validation.\(scenario.name).\(binding.parameter.name)", scope: rootScope)
                let parameterBinders = Set(layout.parameters.map(\.binder))
                var pending = [value]
                while let expression = pending.popLast() {
                    switch expression.operation {
                    case .boundValue(let binder) where parameterBinders.contains(binder):
                        throw invalid(scenario.name, "scenario bindings require closed values without state, parameter, or operator dependencies")
                    case .stateVariable, .operatorReference, .enabledAction, .call:
                        throw invalid(scenario.name, "scenario bindings require closed values without state, parameter, or operator dependencies")
                    default: pending.append(contentsOf: expression.children)
                    }
                }
                bindings[parameter.binder] = value
            }
            let violations = Set(scenario.expectations.compactMap { $0.expected == .violated ? $0.property : nil })
            let expectedViolations = Set(properties.compactMap { property in
                property.reference.map(violations.contains) == true ? property.id : nil
            })
            let expectations = _nativeValidationExpectations(checking: checks, expectingViolations: expectedViolations)
            let deadlock = checkDeadlock ? scenario.deadlockExpectations.first ?? .satisfied : nil
            scenarios.append(.init(publicActionNames: interactions.map(\.name), name: scenario.name, displayLabel: scenario.displayLabel,
                bindings: bindings, expectations: expectations, deadlockExpectation: deadlock,
                behavior: scenario.behaviorSelections.first ?? .specification,
                checkingMode: scenario.checkingModeSelections.first ?? .exhaustive,
                symmetry: selectedSymmetry, fairnessProfileIndex: fairnessProfileIndex,
                view: try scenario.viewSelections.first.map {
                    try lower($0, at: "validation.\(scenario.name).view", scope: rootScope)
                }, postcondition: try scenario.postconditionSelections.first.map {
                    try .init(name: postconditionName, expectation: $0.expected,
                        expression: lower($0.condition, at: "validation.\(scenario.name).postcondition", scope: rootScope))
                }))
        }
        return scenarios
    }

    private func lowerFairnessProfiles(
        _ profiles: [FairnessProfileDecl], base: [CompiledFairnessCondition]
    ) throws -> [CompiledFairnessProfile] {
        let grouped = Set(base.flatMap { condition -> [ActionID] in
            if case .eachActionGroup(let group) = condition.scope { return group.members.map(\.action) }
            return []
        })
        var usedNames = reservedRenderedNames
        return try profiles.enumerated().map { index, profile in
            let names = profile.excludedLabels.map(\.name)
            guard Set(names).count == names.count else {
                throw CompilationDiagnostic(code: .unsupportedFairnessProfile, stage: .binding,
                    path: "fairnessProfiles.\(profile.name)", expected: "distinct eligible process labels",
                    actual: "duplicate exclusions", nextSafeAction: "List each excluded step once.")
            }
            let excluded = try Set(names.map { name in
                guard let id = actionDeclarations.entry(named: name)?.id,
                      grouped.contains(id) else {
                    throw CompilationDiagnostic(code: .unsupportedFairnessProfile, stage: .binding,
                        path: "fairnessProfiles.\(profile.name)", expected: "a step in a compiled process fairness group",
                        actual: name, nextSafeAction: "Exclude a turn covered by the process family’s @Fairness rule.")
                }
                return id
            })
            let filtered = base.compactMap { condition -> CompiledFairnessCondition? in
                guard case .eachActionGroup(let group) = condition.scope else { return condition }
                guard let retained = group.excluding(excluded) else { return nil }
                return .init(scope: .eachActionGroup(retained), isStrong: condition.isStrong,
                    projection: condition.projection, enabledActions: condition.enabledActions)
            }
            var operatorName = "SwiftTLAProfile\(index)"
            while usedNames.contains(operatorName) { operatorName += "_" }
            usedNames.insert(operatorName)
            return .init(name: profile.name, operatorName: operatorName,
                excludedActions: excluded, fairness: filtered)
        }
    }

    mutating func refinementExpression(_ expression: StateExpr, at path: String) throws -> IRExpr {
        try lower(expression, at: path, scope: rootScope)
    }

    mutating func authoredPlusCalPlan(
        _ plan: AuthoredPlusCalAlgorithmPlan
    ) throws -> CompiledAuthoredPlusCalAlgorithmPlan {
        guard let authoredAlgorithm else { throw diagnostic(path: "authoredPlusCal") }
        guard plan.procedures.count == layout.procedures.count else {
            throw CompilationDiagnostic(
                code: .compilationIdentityMismatch,
                stage: .lowering,
                path: "authoredPlusCal.procedures",
                expected: "\(plan.procedures.count) compiled procedure identities",
                actual: "\(layout.procedures.count) layout procedure identities",
                nextSafeAction: "Compile the model again from its current source."
            )
        }
        let propertyPlan = try authoredPlusCalProperties(in: authoredAlgorithm)
        return .init(
            algorithmName: plan.name, name: plan.renderedName,
            sequentialFairness: plan.sequentialFairness,
            shared: try plan.shared.enumerated().map {
                try authoredPlusCalState(
                    $0.element,
                    at: "authoredPlusCal.shared[\($0.offset)]",
                    scope: rootScope
                )
            },
            procedures: try zip(plan.procedures, layout.procedures).enumerated().map { index, value in
                let procedure = value.0
                let path = "authoredPlusCal.procedures[\(index)]"
                try requireDistinct(procedure.parameters.map(\.root), at: "\(path).parameters")
                var scope = rootScope
                for parameter in procedure.parameters {
                    scope.bind(parameter.root, to: try allocateBinder(
                        parameter.root,
                        exactRenderedName: parameter.root,
                        in: scope,
                        at: "\(path).parameters"
                    ))
                }
                return .init(
                    id: value.1.id,
                    parameters: try procedure.parameters.map {
                        try bound($0.root, in: scope, at: "\(path).parameters")
                    },
                    parameterVariables: try procedure.parameters.map {
                        try variable(named: $0.root, at: "\(path).parameters")
                    },
                    locals: try procedure.locals.enumerated().map {
                        try authoredPlusCalState($0.element, at: "\(path).locals[\($0.offset)]", scope: scope)
                    },
                    steps: try procedure.steps.enumerated().map {
                        try authoredPlusCalStep(
                            $0.element,
                            owner: .procedure(algorithm: plan.name, name: procedure.name),
                            at: "\(path).steps[\($0.offset)]",
                            scope: scope
                        )
                    }
                )
            },
            processes: try plan.processes.enumerated().map { index, process in
                let path = "authoredPlusCal.processes[\(index)]"
                var scope = rootScope
                scope.bind("self", to: try allocateBinder(
                    "self",
                    exactRenderedName: "self",
                    in: scope,
                    at: "\(path).binders"
                ))
                let domain = try lower(process.domain, at: "\(path).domain", scope: rootScope)
                let requirements = domain.stateRequirements(operators: operators)
                guard requirements.variables.isEmpty, !requirements.requiresCompleteState else {
                    throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .lowering,
                        path: "\(path).domain", expected: "an immutable process population",
                        actual: "a domain that reads state or action enabledness",
                        nextSafeAction: "Declare the population with immutable parameters or values.")
                }
                return .init(
                    name: process.name,
                    binder: try bound("self", in: scope, at: "\(path).binders"),
                    swiftType: process.swiftType,
                    fixedID: try process.fixedID.map { try lower($0, at: "\(path).id", scope: rootScope) },
                    domain: domain,
                    fairness: process.fairness,
                    fairnessExcludedSteps: Set(try process.fairnessExcludedLabels.map {
                        try controlLocation(.init($0.name), owner: process.owner, at: "\(path).fairness.excluding")
                    }),
                    locals: try process.locals.enumerated().map {
                        try authoredPlusCalState($0.element, at: "\(path).locals[\($0.offset)]", scope: scope)
                    },
                    steps: try process.steps.enumerated().map {
                        try authoredPlusCalStep(
                            $0.element,
                            owner: process.owner,
                            at: "\(path).steps[\($0.offset)]",
                            scope: scope
                        )
                    }
                )
            },
            sequentialSteps: try plan.sequentialSteps.enumerated().map {
                try authoredPlusCalStep(
                    $0.element,
                    owner: .sequential(algorithm: plan.name),
                    at: "authoredPlusCal.sequentialSteps[\($0.offset)]",
                    scope: rootScope
                )
            },
            properties: propertyPlan.properties,
            translatorOwnedPropertyNames: propertyPlan.translatorOwnedNames
        )
    }

    private func authoredPlusCalProperties(
        in algorithm: AlgorithmModel
    ) throws -> (properties: [CompiledPropertyLayout], translatorOwnedNames: Set<String>) {
        func isTranslatorTermination(_ temporal: NamedTemporal) -> Bool {
            guard temporal.name == "Termination", temporal.bindings.isEmpty,
                  case .eventually(let expression) = temporal.expr
            else { return false }
            if algorithm.processes.isEmpty {
                // Each multi-line case runs in its own closure, so a debug build gives its locals their own frame;
                // one frame holding every case's locals took 163 KB of the caller's stack.
                switch expression {
                case .equal(.programCounter, .controlLocation(let location)),
                     .equal(.controlLocation(let location), .programCounter):
                    return location.sourceName == CompilerControlSymbol.done.rawValue
                default:
                    return false
                }
            }
            func finishedProcess(in predicate: StateExpr) -> StateExpr? {
                switch predicate {
                case .equal(.functionApply(.programCounter, let id), .controlLocation(let location)),
                     .equal(.controlLocation(let location), .functionApply(.programCounter, let id)):
                    return location.sourceName == CompilerControlSymbol.done.rawValue ? id : nil
                default:
                    return nil
                }
            }

            func population(_ domain: StateExpr) -> StateExpr {
                guard let members = domain.literalSetMembers else { return domain }
                return .value(.set(Set(members)))
            }

            var remaining = Set(algorithm.processes.map { population($0.domain) })
            var predicates = [expression]
            while let predicate = predicates.popLast() {
                let domain: StateExpr
                switch predicate {
                case .and(let lhs, let rhs):
                    predicates.append(contentsOf: [lhs, rhs])
                    continue
                case .forAll(let set, let binding, let body):
                    guard finishedProcess(in: body) == .variable(binding) else { return false }
                    domain = set
                default:
                    guard let id = finishedProcess(in: predicate) else { return false }
                    domain = .setLiteral([id])
                }
                guard remaining.remove(population(domain)) != nil else { return false }
            }
            return remaining.isEmpty
        }

        func property(
            kind: CompiledDeclaration.Kind,
            named name: String,
            at path: String
        ) throws -> CompiledPropertyLayout {
            let properties = kind == .temporalProperty ? layout.temporalProperties : layout.stateProperties
            guard let property = properties.first(where: { $0.declaration.name == name }) else {
                throw diagnostic(path: path, actual: "unresolved property '\(name)'")
            }
            return property
        }

        func collect(
            _ components: [AlgorithmComponentModel],
            path: String
        ) throws -> (properties: [CompiledPropertyLayout], translatorOwnedNames: Set<String>) {
            var properties: [CompiledPropertyLayout] = []
            var translatorOwnedNames: Set<String> = []
            for (index, component) in components.enumerated() {
                let componentPath = "\(path)[\(index)]"
                switch component {
                case .invariant(let invariant):
                    properties.append(try property(kind: .invariant, named: invariant.name, at: componentPath))
                case .reachable(let predicate):
                    properties.append(try property(kind: .reachability, named: predicate.name, at: componentPath))
                case .temporal(let temporal):
                    if isTranslatorTermination(temporal) {
                        translatorOwnedNames.insert(temporal.name)
                    } else if temporal.name == "Termination" {
                        throw CompilationDiagnostic(
                            code: .duplicateRenderedModuleDefinition,
                            stage: .rendering,
                            path: componentPath,
                            expected: "the translator's standard Termination predicate for this process family",
                            actual: "a distinct property named Termination",
                            nextSafeAction: "Give the property a distinct name, or declare the standard process termination property."
                        )
                    } else {
                        properties.append(try property(kind: .temporalProperty, named: temporal.name, at: componentPath))
                    }
                case .process(let process):
                    let nested = try collect(process.components, path: "\(componentPath).components")
                    properties += nested.properties
                    translatorOwnedNames.formUnion(nested.translatorOwnedNames)
                case .shared, .procedure, .formalOperator, .stateConstraint, .actionConstraint, .invalidPlacement, .local, .step:
                    continue
                }
            }
            return (properties, translatorOwnedNames)
        }

        var plan = try collect(algorithm.components, path: "components")
        // A struct model declares its temporal properties on the model, outside the process body.
        if let terminationProperty, isTranslatorTermination(terminationProperty) {
            plan.translatorOwnedNames.insert(terminationProperty.name)
        }
        return plan
    }

    private mutating func authoredPlusCalState(
        _ declaration: AlgorithmStateModel,
        at path: String,
        scope: BindingScope
    ) throws -> CompiledAuthoredPlusCalState {
        let initialization: CompiledAuthoredPlusCalState.Initialization
        switch declaration.initialization {
        case .value(let value): initialization = .expression(.value(.init(formal: value)))
        case .closed(let expression):
            initialization = .expression(.value(.init(formal: try closedValue(expression, at: "\(path).initialization"))))
        case .expression(let expression):
            initialization = .expression(try lower(expression, at: "\(path).initialization", scope: scope))
        case .memberOf(let expression):
            initialization = .memberOf(try lower(expression, at: "\(path).initialization", scope: scope))
        }
        return .init(
            variable: try variable(named: declaration.root, at: "\(path).declaration"),
            initialization: initialization
        )
    }

    private mutating func authoredPlusCalStep(
        _ step: AlgorithmStepModel,
        owner: ControlOwner,
        at path: String,
        scope: BindingScope
    ) throws -> CompiledAuthoredPlusCalStep {
        .init(
            label: try controlLocation(.init(step.label.name), owner: owner, at: "\(path).label"),
            statements: try authoredPlusCalStatements(
                step.statements,
                owner: owner,
                at: "\(path).statements",
                scope: scope
            ),
            loopCondition: try lowerOptional(step.loopCondition, at: "\(path).condition", scope: scope)
        )
    }

    private mutating func authoredPlusCalStatements(
        _ statements: [AlgorithmStatementModel],
        owner: ControlOwner,
        at path: String,
        scope: BindingScope
    ) throws -> [CompiledAuthoredPlusCalStatement] {
        enum Task {
            case visit(AlgorithmStatementModel, String, BindingScope)
            case assemble(Int, ([CompiledAuthoredPlusCalStatement]) -> CompiledAuthoredPlusCalStatement)
        }
        var tasks: [Task] = []
        var result: [CompiledAuthoredPlusCalStatement] = []
        func enqueue(_ block: [AlgorithmStatementModel], _ path: String, _ scope: BindingScope) {
            for index in block.indices.reversed() {
                tasks.append(.visit(block[index], "\(path)[\(index)]", scope))
            }
        }
        enqueue(statements, path, scope)
        while let task = tasks.popLast() {
            let statement: AlgorithmStatementModel
            let statementPath: String
            let scope: BindingScope
            switch task {
            case let .visit(node, path, bindings):
                (statement, statementPath, scope) = (node, path, bindings)
            case let .assemble(count, build):
                let body = Array(result.suffix(count))
                result.removeLast(count)
                result.append(build(body))
                continue
            }
            switch statement {
            case .rejected(let diagnostic):
                throw invalidAuthoredPlusCalStatement(diagnostic.rawValue, at: statementPath)
            case .when(let expression, _, _):
                result.append(.when(try lower(expression, at: "\(statementPath).condition", scope: scope)))
            case .assert(let expression):
                // pcal.trans emits TLC!Assert. Reserve its names before assigning binders.
                requiredStandardModules.insert(.tlc)
                result.append(.assert(try lower(expression, at: "\(statementPath).condition", scope: scope)))
            case .set(let target, let value):
                result.append(.set(
                    target: try authoredPlusCalLValue(target, at: "\(statementPath).target", scope: scope),
                    value: try lower(value, at: "\(statementPath).value", scope: scope)
                ))
            case .parallel(let assignments):
                result.append(.parallel(try assignments.enumerated().map { assignmentIndex, assignment in
                    let assignmentPath = "\(statementPath)[\(assignmentIndex)]"
                    return .init(
                        target: try authoredPlusCalLValue(assignment.target, at: "\(assignmentPath).target", scope: scope),
                        value: try lower(assignment.value, at: "\(assignmentPath).value", scope: scope)
                    )
                }))
            case .letBinding(let definition, let value, let body):
                let nested = try bind([definition.name], at: "\(statementPath).binder", scope: scope)
                let binder = try bound(definition.name, in: nested, at: "\(statementPath).binder")
                let expression = try lower(value, at: "\(statementPath).value", scope: scope)
                tasks.append(.assemble(body.count) { .letBinding(variable: binder, value: expression, $0) })
                enqueue(body, "\(statementPath).body", nested)
            case .with(let variable, let value, let body):
                let nested = try bind([variable], at: "\(statementPath).binder", scope: scope)
                let binder = try bound(variable, in: nested, at: "\(statementPath).binder")
                let source = try lower(value, at: "\(statementPath).source", scope: scope)
                tasks.append(.assemble(body.count) { .with(variable: binder, source: source, $0) })
                enqueue(body, "\(statementPath).body", nested)
            case .ifElse(let condition, let then, let otherwise):
                let predicate = try lower(condition, at: "\(statementPath).condition", scope: scope)
                let split = then.count
                tasks.append(.assemble(split + otherwise.count) {
                    .ifElse(predicate, Array($0.prefix(split)), Array($0.dropFirst(split)))
                })
                enqueue(otherwise, "\(statementPath).else", scope)
                enqueue(then, "\(statementPath).then", scope)
            case .either(let first, let second):
                let split = first.count
                tasks.append(.assemble(split + second.count) {
                    .either(Array($0.prefix(split)), Array($0.dropFirst(split)))
                })
                enqueue(second, "\(statementPath).second", scope)
                enqueue(first, "\(statementPath).first", scope)
            case .choose:
                throw invalidAuthoredPlusCalStatement("choose", at: statementPath)
            case .goto(let label):
                result.append(.goto(try controlLocation(.init(label.name), owner: owner, at: "\(statementPath).label")))
            case .call(let target, let arguments):
                guard let procedure = layout.procedures.first(where: { $0.name == target })?.id else {
                    throw diagnostic(path: "\(statementPath).procedure")
                }
                result.append(.call(
                    target: procedure,
                    arguments: try arguments.enumerated().map {
                        try lower($0.element, at: "\(statementPath).arguments[\($0.offset)]", scope: scope)
                    }
                ))
            case .return: result.append(.return)
            case .stop:
                result.append(.goto(try controlLocation(.init(CompilerControlSymbol.done.rawValue),
                    owner: owner, at: "\(statementPath).label")))
            case .skip: result.append(.skip)
            }
        }
        return result
    }

    private mutating func authoredPlusCalLValue(
        _ target: AlgorithmLValueModel,
        at path: String,
        scope: BindingScope
    ) throws -> CompiledAuthoredPlusCalLValue {
        switch target {
        case .root(let name): return .root(try variable(named: name, at: "\(path).root"))
        case .field(let base, let name):
            return .field(try authoredPlusCalLValue(base, at: "\(path).base", scope: scope), name)
        case .function(let base, let key):
            return .function(
                base: try authoredPlusCalLValue(base, at: "\(path).base", scope: scope),
                key: try lower(key, at: "\(path).key", scope: scope)
            )
        case .element(let base, let index):
            return .element(
                base: try authoredPlusCalLValue(base, at: "\(path).base", scope: scope),
                index: try lower(index, at: "\(path).index", scope: scope)
            )
        }
    }

    private func invalidAuthoredPlusCalStatement(
        _ statement: String,
        at path: String
    ) -> CompilationDiagnostic {
        .init(
            code: .invalidAuthoredPlusCalPlan,
            stage: .lowering,
            path: path,
            expected: "a projected authored PlusCal statement",
            actual: statement,
            nextSafeAction: "Compile the model from its current source."
        )
    }

    private func orderedEnabledActions(
        _ actions: CompiledActionCatalog,
        operators: CompiledOperators
    ) throws -> (indices: [Int], dependencies: [ActionID: Set<ActionID>]) {
        // Actions are numbered from one in declaration order. The generated machines order the numbers so
        // that each action comes after the actions its ENABLED tests read, and close each action's reads.
        let numbers = Dictionary(actions.enumerated().map { ($1.id, $0 + 1) }) { first, _ in first }
        let dependencies = actions.map { action in
            action.bindings.reduce(into: action.body.enabledActionDependencies(operators: operators)) {
                $0.formUnion($1.domain.stateRequirements(operators: operators).enabledActions)
            }.compactMap { numbers[$0] }.sorted()
        }
        let order = try DependencyOrder.run(.init(dependencies: dependencies))
        guard order.cycle.isEmpty else {
            let unresolved = Set(actions.indices.filter { order.rank[$0] == 0 }.map { actions[$0].id })
            let names = actions.filter { unresolved.contains($0.id) }.map(\.declaration.name)
            throw CompilationDiagnostic(
                code: .cyclicActionEnabledness,
                stage: .lowering,
                path: "actions",
                expected: "acyclic ENABLED action dependencies",
                actual: "unresolved ENABLED dependencies among actions \(names.joined(separator: ", "))",
                nextSafeAction: "Break the ENABLED dependency cycle between actions."
            )
        }
        // An action's transitive reads are the actions the search with no goal reaches from its own reads.
        let transitive = try Dictionary(actions.indices.map { index in
            let search = try ShortestTraceSearch.run(.init(successors: dependencies, initial: dependencies[index]))
            return (actions[index].id, Set(actions.indices.filter { search.level[$0] > 0 }.map { actions[$0].id }))
        }) { first, _ in first }
        return (order.order.map { $0 - 1 }, transitive)
    }

    private func orderedInitializations(
        _ initializations: [VariableID: CompiledVariableInitialization],
        operators: CompiledOperators
    ) throws -> [(variable: VariableID, initialization: CompiledVariableInitialization)] {
        // Variables are numbered from one in declaration order; the generated machine orders the numbers.
        let numbers = Dictionary(layout.variables.enumerated().map { ($1.id, $0 + 1) }) { first, _ in first }
        var declared: [(variable: VariableID, initialization: CompiledVariableInitialization)] = []
        var dependencies: [[Int]] = []
        for variable in layout.variables {
            guard let initialization = initializations[variable.id] else {
                throw CompilationDiagnostic(
                    code: .missingVariableInitializer,
                    stage: .lowering,
                    path: "variables.\(variable.declaration.name).initialization",
                    expected: "one typed variable initializer",
                    actual: "no initializer was lowered",
                    nextSafeAction: "Declare one fixed, expression, or finite-domain initializer."
                )
            }
            let analysis: CompiledStateRequirements
            switch initialization {
            case .value(let expression), .memberOf(let expression):
                analysis = expression.stateRequirements(operators: operators)
            }
            if analysis.requiresCompleteState {
                throw CompilationDiagnostic(
                    code: .actionEnablednessInInitializer,
                    stage: .lowering,
                    path: "variables.\(variable.declaration.name).initialization",
                    expected: "an initializer that can be evaluated before a complete state exists",
                    actual: "the initializer evaluates action enabledness",
                    nextSafeAction: "Initialize the variable from values and previously initialized variables."
                )
            }
            declared.append((variable.id, initialization))
            dependencies.append(analysis.variables.compactMap { numbers[$0] }.sorted())
        }
        let ordering = try DependencyOrder.run(.init(dependencies: dependencies))
        guard ordering.cycle.isEmpty else {
            let names = ordering.cycle.map { layout.variables[$0 - 1].declaration.name }
            throw CompilationDiagnostic(
                code: .cyclicVariableInitialization,
                stage: .lowering,
                path: "variables.\(names.first ?? "unknown").initialization",
                expected: "an acyclic variable-initialization dependency graph",
                actual: "dependency cycle \(names.joined(separator: " -> "))",
                nextSafeAction: "Break the cycle so each initial value depends only on independently initialized variables."
            )
        }
        return ordering.order.map { declared[$0 - 1] }
    }

    private mutating func lower(
        _ condition: FairnessCondition,
        actions: CompiledActionCatalog,
        at path: String
    ) throws -> CompiledFairnessCondition {
        let action: ActionID
        let arguments: [CompiledValue]?
        switch condition {
        case .projected(let condition, let projection):
            let base = try lower(condition, actions: actions, at: path)
            let value = try lower(projection, at: "\(path).projection", scope: rootScope)
            return .init(scope: base.scope, isStrong: base.isStrong, projection: value, preserved: base.preserved)
        case .weakFairnessNextPreserving(let value):
            return .init(scope: .next, isStrong: false, preserved: try lower(value, at: "\(path).preserving", scope: rootScope))
        case .weakFairnessNext:
            return .init(scope: .next, isStrong: false)
        case .strongFairnessNext:
            return .init(scope: .next, isStrong: true)
        case .weakFairnessActionGroup(let names), .strongFairnessActionGroup(let names):
            guard !names.isEmpty, Set(names).count == names.count else {
                throw CompilationDiagnostic(code: .unknownReference, stage: .binding, path: path,
                    expected: "distinct actions in a fairness disjunction", actual: names.joined(separator: ", "),
                    nextSafeAction: "List each action at most once in the @Fairness rule’s anyOf: argument.")
            }
            let ids = try names.map { try self.action(named: $0, at: "\(path).action") }
            return .init(scope: .actionGroup(ids), isStrong: condition.isStrong)
        case .weakFairnessEachAction(let name), .strongFairnessEachAction(let name):
            let id = try self.action(named: name, at: "\(path).action")
            let compiled = actions[id.ordinal]
            for binding in compiled.bindings {
                let requirements = binding.domain.stateRequirements(operators: operators)
                guard requirements.variables.isEmpty, !requirements.requiresCompleteState else {
                    throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .lowering,
                        path: "\(path).domain", expected: "immutable per-instance fairness domains",
                        actual: "a domain that reads state or action enabledness",
                        nextSafeAction: "Declare fairness populations with immutable parameters or values.")
                }
            }
            return .init(scope: .eachAction(id), isStrong: condition.isStrong)
        case .weakFairnessEachActionGroup(let names), .strongFairnessEachActionGroup(let names):
            guard !names.isEmpty, Set(names).count == names.count else {
                throw CompilationDiagnostic(code: .unknownReference, stage: .binding, path: path,
                    expected: "distinct actions in a process fairness group", actual: names.joined(separator: ", "),
                    nextSafeAction: "Name each eligible process step once.")
            }
            let sourceBindings = names.compactMap { name in
                actionDeclarations.entry(named: name)?.source.bindings.first
            }
            guard sourceBindings.count == names.count,
                  let firstBinding = sourceBindings.first,
                  sourceBindings.allSatisfy({ $0.domain == firstBinding.domain &&
                      $0.generatedSwiftType == firstBinding.generatedSwiftType }) else {
                throw CompilationDiagnostic(code: .unknownReference, stage: .binding, path: path,
                    expected: "actions over the same process population", actual: names.joined(separator: ", "),
                    nextSafeAction: "Use actions from the same @Process family in the quantified @Fairness rule.")
            }
            let ids = try names.map { try self.action(named: $0, at: "\(path).action") }
            guard let group = actions.bindProcessFairnessGroup(ids) else { throw diagnostic(path: path) }
            for id in ids {
                let action = actions[id.ordinal]
                for binding in action.bindings {
                    let requirements = binding.domain.stateRequirements(operators: operators)
                    guard requirements.variables.isEmpty, !requirements.requiresCompleteState else {
                        throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .lowering,
                            path: "\(path).domain", expected: "an immutable process fairness population",
                            actual: "a domain that reads state or action enabledness",
                            nextSafeAction: "Use @In with a fixed domain for the process family and its fairness parameter.")
                    }
                }
            }
            return .init(scope: .eachActionGroup(group), isStrong: condition.isStrong)
        case .weakFairness(let name):
            action = try self.action(named: name, at: "\(path).action")
            arguments = nil
        case .strongFairness(let name):
            action = try self.action(named: name, at: "\(path).action")
            arguments = nil
        case .weakFairnessActionCall(let value), .strongFairnessActionCall(let value):
            action = try self.action(named: value.name, at: "\(path).action")
            arguments = value.arguments.map(CompiledValue.init(formal:))
            for (index, argument) in value.arguments.enumerated() {
                try validateValue(argument, at: "\(path).arguments[\(index)]")
            }
        }
        let compiled = actions[action.ordinal]
        if let arguments, accepts(arguments, for: compiled) == false {
            let renderedArguments = try arguments.map { try $0.rendered(using: layout) }
            throw CompilationDiagnostic(
                code: .unknownReference,
                stage: .lowering,
                path: path,
                expected: "a declared finite action call",
                actual: "fairness references '\(formalActionCall(named: compiled.declaration.name, arguments: renderedArguments))'",
                nextSafeAction: "Use an action call declared by the source model."
            )
        }
        let scope: CompiledFairnessCondition.Scope
        if let arguments {
            scope = .actionCall(.init(action: action, arguments: arguments))
        } else {
            scope = .action(action)
        }
        return .init(scope: scope, isStrong: condition.isStrong)
    }

    private mutating func lower(_ declaration: SourceActionDeclarations.Entry) throws -> SourceActionDeclarations.Definition {
        let action = declaration.source
        if let issue = action.sourceIssue {
            throw issue.compilationDiagnostic(stage: .binding, path: "actions.\(action.name).bindings")
        }
        var scope = rootScope
        let bindings = try lowerBindings(action.bindings, at: "actions.\(action.name)", scope: &scope)
        let body = try lower(action.body, at: "actions.\(action.name).body", scope: scope)
        try body.verifyBranchwiseContinuation(at: "actions.\(action.name).body")
        return declaration.definition(bindings: bindings, body: body)
    }

    private mutating func lowerBindings(_ bindings: [ActionBinding], at path: String,
                                       scope: inout BindingScope) throws -> [CompiledActionBinding] {
        try bindings.map { binding in
            let domain = try lower(binding.domain, at: "\(path).bindings.\(binding.name).domain", scope: scope)
            let binder = try allocateBinder(binding.name, in: scope, at: "\(path).bindings.\(binding.name)")
            scope.bind(binding.name, to: binder)
            return CompiledActionBinding(binder: binder, sourceName: binding.name,
                domain: domain, generatedSwiftType: binding.generatedSwiftType)
        }
    }

    private func accepts(_ arguments: [CompiledValue], for action: CompiledAction) -> Bool {
        arguments.count == action.bindings.count
            && zip(arguments, action.bindings).allSatisfy { argument, binding in
                binding.literalMembers?.contains(argument) == true
            }
    }

    private mutating func lowerOptional(
        _ expression: StateExpr?,
        at path: String,
        scope: BindingScope
    ) throws -> IRExpr? {
        guard let expression else { return nil }
        return try lower(expression, at: path, scope: scope)
    }

    private mutating func lower(
        _ expression: StateExpr,
        at path: String,
        scope: BindingScope
    ) throws -> IRExpr {
        try lowerWithReferences(expression, at: path, scope: scope).expression
    }

    private mutating func lowerFormalDefinitions(
        _ definitions: [FormalOperatorDefinition], scope: BindingScope
    ) throws -> [CompiledOperatorDefinition] {
        let lowered = try definitions.map { definition in
            let path = "formalOperators.\(definition.name)"
            if let issue = definition.sourceIssue {
                throw issue.compilationDiagnostic(stage: .binding, path: path)
            }
            guard let id = scope.operators[definition.name] else { throw diagnostic(path: path) }
            let boundScope = try bind(definition.parameters, at: "\(path).parameters", scope: scope)
            let parameters = try compiledParameters(definition.parameters, scope: boundScope, at: "\(path).parameters")
            let body = try lowerWithReferences(definition.body, at: "\(path).body", scope: boundScope)
            return (id: id, parameters: parameters, body: body, declaredResultType: definition.declaredResultType,
                eager: definition.evaluatesArgumentsEagerly)
        }
        let numbers = Dictionary(uniqueKeysWithValues: lowered.enumerated().map { ($1.id, $0) })
        let calls = lowered.map { $0.body.operatorReferences.compactMap { numbers[$0] }.sorted() }
        // If every reference goes to an earlier definition, there is no cycle.
        let canRecur = calls.enumerated().contains { index, callees in callees.contains { $0 >= index } }
        let recursive = canRecur ? try CallCycles(successors: calls).recursive : []
        return lowered.enumerated().map { index, definition in
            CompiledOperatorDefinition(id: definition.id, parameters: definition.parameters, domain: nil,
                body: definition.body.expression, isRecursive: recursive.contains(index),
                capturedBindings: [], enclosingBindings: [], referencedOperators: [], declaredResultType: definition.declaredResultType,
                evaluatesArgumentsEagerly: definition.eager)
        }
    }

    private mutating func lowerWithReferences(
        _ expression: StateExpr,
        at path: String,
        scope: BindingScope
    ) throws -> (expression: IRExpr, operatorReferences: Set<OperatorID>) {
        var tasks = [StateLoweringTask.expression(expression, path: path, scope: scope)]
        var lowered: [LoweredStateExpression] = []
        while let task = tasks.popLast() {
            switch task {
            case .expression(let expression, let path, let scope):
                switch expression {
                case .sourceIssue(let issue): throw issue.compilationDiagnostic(stage: .lowering, path: path)
                case .stringSet:
                    lowered.append(.init(expression: .init(operation: .stringSet, children: []), operatorReferences: []))
                case .typeParameterValues(let name):
                    lowered.append(.init(expression: .init(operation: .typeParameterValues(name), children: []), operatorReferences: []))
                case .integerSet:
                    try { () throws in
                    requiredStandardModules.insert(.integers)
                    lowered.append(.init(expression: .init(operation: .integerSet, children: []), operatorReferences: []))
                    }()
                case .value(let value):
                    try { () throws in
                    try validateValue(value, at: path)
                    lowered.append(.init(expression: .value(.init(formal: value)), operatorReferences: []))
                    }()
                case .currentProcess:
                    try { () throws in
                    throw CompilationDiagnostic(
                        code: .unknownReference,
                        stage: .binding,
                        path: path,
                        expected: "a process scope",
                        actual: "current-process identity outside an algorithm process",
                        nextSafeAction: "Use current-process identity inside an algorithm process."
                    )
                    }()
                case .processLocalFamily(let name):
                    try { () throws in
                    throw CompilationDiagnostic(
                        code: .unknownReference,
                        stage: .binding,
                        path: path,
                        expected: "a process-local declaration lowered from an algorithm",
                        actual: "process-local family '\(name)' outside algorithm lowering",
                        nextSafeAction: "Use process-local state inside its declaring algorithm process."
                    )
                    }()
                case .programCounter:
                    try { () throws in
                    guard let variable = layout.programCounterID() else { throw diagnostic(path: path) }
                    lowered.append(.init(expression: .stateVariable(variable), operatorReferences: []))
                    }()
                case .procedureStack:
                    try { () throws in
                    guard let variable = layout.procedureStackID() else { throw diagnostic(path: path) }
                    lowered.append(.init(expression: .stateVariable(variable), operatorReferences: []))
                    }()
                case .variable(let name):
                    try { () throws in
                    let expression = try value(named: name, scope: scope, at: path)
                    let references: Set<OperatorID>
                    if case .operatorReference(let operation) = expression.operation { references = [operation] }
                    else { references = [] }
                    let bindings: Set<BinderID>
                    if case .boundValue(let binder) = expression.operation { bindings = [binder] }
                    else { bindings = [] }
                    lowered.append(.init(expression: expression, operatorReferences: references, bindingReferences: bindings))
                    }()
                case .parameter(let reference):
                    try { () throws in
                    guard let parameter = layout.parameters.first(where: { $0.reference == reference }) else {
                        throw CompilationDiagnostic(
                            code: .unknownReference, stage: .binding, path: path,
                            expected: "a parameter owned by this model",
                            actual: "foreign or undeclared parameter '\(reference.name)'",
                            nextSafeAction: "Use a configuration property declared on this model.")
                    }
                    lowered.append(.init(expression: .boundValue(parameter.binder), operatorReferences: [],
                        bindingReferences: [parameter.binder]))
                    }()
                case .checkingRegister(let reference), .setCheckingRegister(let reference, _):
                    try { () throws in
                    guard let register = layout.checkingRegisters.first(where: { $0.reference == reference }) else {
                        throw CompilationDiagnostic(code: .unknownReference, stage: .binding, path: path,
                            expected: "a checking register owned by this model",
                            actual: "foreign or undeclared register '\(reference.name)'",
                            nextSafeAction: "Refer to a checking register attached to this model.")
                    }
                    requiredStandardModules.insert(.tlc)
                    if case .setCheckingRegister(_, let value) = expression {
                        scheduleUnary(value, at: path, scope: scope,
                            operation: .setCheckingRegister(register.id), on: &tasks)
                    } else {
                        lowered.append(.init(expression: .init(operation: .checkingRegister(register.id), children: []), operatorReferences: []))
                    }
                    }()
                case .checkingLevel:
                    try { () throws in
                    requiredStandardModules.insert(.tlc)
                    lowered.append(.init(expression: .init(operation: .checkingLevel, children: []), operatorReferences: []))
                    }()
                case .checkingDiameter:
                    try { () throws in
                    requiredStandardModules.insert(.tlc)
                    lowered.append(.init(expression: .init(operation: .checkingDiameter, children: []), operatorReferences: []))
                    }()
                case .controlLocation(let reference):
                    try { () throws in
                    let matches = layout.controlLocations.filter { location in
                        location.sourceName == reference.sourceName
                            && (reference.owner.map { $0 == location.owner } ?? true)
                    }
                    guard matches.count == 1, let location = matches.first?.id else {
                        throw CompilationDiagnostic(
                            code: .unknownControlLocation,
                            stage: .binding,
                            path: path,
                            expected: "a control location declared by the source algorithm",
                            actual: "unresolved control location '\(reference.sourceName)'",
                            nextSafeAction: "Use a control location declared in the same algorithm scope."
                        )
                    }
                    lowered.append(.init(expression: .controlLocation(location), operatorReferences: []))
                    }()
                case .enabledAction(let name, let argument):
                    try { () throws in
                    let id = try action(named: name, at: path)
                    if let argument {
                        scheduleUnary(argument, at: path, scope: scope, operation: .enabledAction(id), on: &tasks)
                    } else {
                        lowered.append(.init(expression: .enabledAction(id), operatorReferences: []))
                    }
                    }()
                case .assertView(let value, let shape):
                    try { () throws in
                    guard shape.isSupported else {
                        throw CompilationDiagnostic(
                            code: .unsupportedGeneratedValueShape, stage: .validation, path: path,
                            expected: "a supported explicit formal value shape",
                            actual: "unsupported explicit view shape '\(shape)'",
                            nextSafeAction: "Use a supported value shape for this explicit union view."
                        )
                    }
                    requiredStandardModules.formUnion(shape.requiredStandardModules)
                    schedule([(value, path)], at: path, scope: scope,
                             build: { .assertView($0[0].expression, shape) }, on: &tasks)
                    }()
                case .negate(let value): scheduleUnary(value, at: path, scope: scope, operation: .negate, on: &tasks)
                case .stutteringStep(let value, let predicate):
                    try { () throws in
                    guard scope.allowsNextState else {
                        throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .lowering,
                            path: path, expected: "a stuttering step inside an always transition predicate",
                            actual: "a stuttering step in a state-only or primed expression",
                            nextSafeAction: "Use alwaysStep to declare a transition property.")
                    }
                    var valueScope = scope
                    valueScope.allowsNextState = false
                    schedule([(value, "\(path).value"), (predicate, "\(path).predicate")],
                        at: path, scope: scope, childScopes: [valueScope, scope],
                        build: { .init(operation: .stutteringStep, children: $0.map(\.expression)) }, on: &tasks)
                    }()
                case .nextState(let value):
                    try { () throws in
                    guard scope.allowsNextState else {
                        throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .lowering,
                            path: path, expected: "one successor-state read inside an always transition predicate",
                            actual: "a successor-state read in a state-only or already primed expression",
                            nextSafeAction: "Use before and after values inside an alwaysStep predicate.")
                    }
                    var successorScope = scope
                    successorScope.allowsNextState = false
                    scheduleUnary(value, at: path, scope: successorScope, operation: .nextState, on: &tasks)
                    }()
                case .not, .and, .or, .ifThenElse:
                    scheduleBooleanBranch(expression, at: path, scope: scope, on: &tasks)
                case .printReturning(let value, let result):
                    requiredStandardModules.insert(.tlc)
                    scheduleBinary(value, result, at: path, scope: scope, operation: .printReturning, on: &tasks)
                case .printT(let value):
                    requiredStandardModules.insert(.tlc)
                    scheduleUnary(value, at: path, scope: scope, operation: .printT, on: &tasks)
                case .cardinality(let value): scheduleUnary(value, at: path, scope: scope, operation: .cardinality, on: &tasks)
                case .powerSet(let value): scheduleUnary(value, at: path, scope: scope, operation: .powerSet, on: &tasks)
                case .sequenceSet(let value): scheduleUnary(value, at: path, scope: scope, operation: .sequenceSet, on: &tasks)
                case .unionAll(let value): scheduleUnary(value, at: path, scope: scope, operation: .unionAll, on: &tasks)
                case .tupleLength(let value): scheduleUnary(value, at: path, scope: scope, operation: .tupleLength, on: &tasks)
                case .tupleHead(let value): scheduleUnary(value, at: path, scope: scope, operation: .tupleHead, on: &tasks)
                case .tupleTail(let value): scheduleUnary(value, at: path, scope: scope, operation: .tupleTail, on: &tasks)
                case .domain(let value): scheduleUnary(value, at: path, scope: scope, operation: .domain, on: &tasks)
                case .sequenceFromSet(let value): scheduleUnary(value, at: path, scope: scope, operation: .sequenceFromSet, on: &tasks)
                case .sequenceFromFunction(let value): scheduleUnary(value, at: path, scope: scope, operation: .sequenceFromFunction, on: &tasks)
                case .add(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .add, on: &tasks)
                case .subtract(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .subtract, on: &tasks)
                case .multiply(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .multiply, on: &tasks)
                case .divide(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .divide, on: &tasks)
                case .modulo(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .modulo, on: &tasks)
                case .swiftQuotient(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .swiftQuotient, on: &tasks)
                case .swiftRemainder(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .swiftRemainder, on: &tasks)
                case .integerDivide(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .integerDivide, on: &tasks)
                case .equal(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .equal, on: &tasks)
                case .notEqual(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .notEqual, on: &tasks)
                case .lessThan(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .lessThan, on: &tasks)
                case .lessOrEqual(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .lessOrEqual, on: &tasks)
                case .greaterThan(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .greaterThan, on: &tasks)
                case .greaterOrEqual(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .greaterOrEqual, on: &tasks)
                case .in(let lhs, let rhs):
                    try { () throws in
                    schedule([(lhs, "\(path).left"), (rhs, "\(path).right")], at: path, scope: scope,
                        build: { operands in
                            let lowered = operands.map(\.expression)
                            let result = IRExpr(operation: .in, children: lowered)
                            guard MembershipLoweringContract.matches(source: expression,
                                loweredOperands: lowered, result: result) else {
                                throw Self.invalidTraversal(at: path)
                            }
                            return result
                        }, on: &tasks)
                    }()
                case .subset(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .subset, on: &tasks)
                case .union(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .union, on: &tasks)
                case .intersection(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .intersection, on: &tasks)
                case .setDifference(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .setDifference, on: &tasks)
                case .tupleDynamicAccess(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .tupleDynamicAccess, on: &tasks)
                case .tupleAppend, .tupleConcatenate, .tupleRemoving, .tuplePrefix:
                    scheduleSequenceBinary(expression, at: path, scope: scope, on: &tasks)
                case .sequenceSelect(let sequence, let name, let predicate):
                    try { () throws in
                    let nested = try bind([name], at: "\(path).binder", scope: scope)
                    scheduleBinding(sequence, predicate, binder: try bound(name, in: nested, at: path), at: path, scope: scope, bodyScope: nested, build: IRExpr.sequenceSelect, on: &tasks)
                    }()
                case .functionApply(.variable(let name), let argument)
                    where scope.values[name] == nil && scope.operators.keys.contains(name):
                    try { () throws in
                    let operation = try operatorID(named: name, arity: 1, scope: scope, at: path)
                    let isBounded = boundedLocalOperators.contains(operation)
                    schedule(
                        [(argument, "\(path).right")],
                        at: path,
                        scope: scope,
                        operatorReferences: [operation],
                        build: {
                            isBounded
                                ? .init(operation: .functionApply, children: [.operatorReference(operation), $0[0].expression])
                                : .operatorApplication(.reference(operation, arity: 1), [.value($0[0].expression)])
                        },
                        on: &tasks
                    )
                    }()
                case .functionApply(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .functionApply, on: &tasks)
                case .functionSet(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .functionSet, on: &tasks)
                case .randomSubset(let count, let domain): scheduleBinary(count, domain, at: path, scope: scope, operation: .randomSubset, on: &tasks)
                case .randomElement(let domain): scheduleUnary(domain, at: path, scope: scope, operation: .randomElement, on: &tasks)
                case .setSum(let lhs, let rhs): scheduleBinary(lhs, rhs, at: path, scope: scope, operation: .setSum, on: &tasks)
                case .integerRange(let lower, let upper):
                    schedule([(lower, "\(path).lower"), (upper, "\(path).upper")], at: path, scope: scope, build: { .integerRange($0[0].expression, $0[1].expression) }, on: &tasks)
                case .setLiteral(let values):
                    schedule(indexed(values, at: path), at: path, scope: scope, build: { .setLiteral($0.map(\.expression)) }, on: &tasks)
                case .typedEmptySet(let element):
                    lowered.append(.init(expression: .init(operation: .setLiteral, resultType: .set(element.type), children: []),
                        operatorReferences: []))
                case .tupleLiteral(let values):
                    schedule(indexed(values, at: path), at: path, scope: scope, build: { .tupleLiteral($0.map(\.expression)) }, on: &tasks)
                case .tupleAccess(let value, let index):
                    schedule([(value, path)], at: path, scope: scope, build: { .tupleAccess($0[0].expression, index) }, on: &tasks)
                case .recordLiteral(let record):
                    try { () throws in
                    var seen: Set<String> = []
                    let fields = try record.fields.enumerated().map { index, item in
                        let fieldPath = "\(path).fields[\(index)]"
                        guard seen.insert(item.name).inserted else {
                            throw CompilationDiagnostic(
                                code: .duplicateRecordField,
                                stage: .validation,
                                path: "\(fieldPath).declaration",
                                expected: "one declaration for each record field",
                                actual: "a repeated record field '\(item.name)'",
                                nextSafeAction: "Give each record field a distinct name."
                            )
                        }
                        return (
                            name: try fieldName(item.name, at: "\(fieldPath).declaration"),
                            expression: item.value,
                            path: "\(fieldPath).value"
                        )
                    }
                    schedule(fields.map { ($0.expression, $0.path) }, at: path, scope: scope, build: { values in
                        .recordLiteral(zip(fields, values).map { field, value in
                            .init(name: field.name, value: value.expression)
                        }, type: record.nativeType ?? .unknown)
                    }, on: &tasks)
                    }()
                case .recordAccess(let value, let name):
                    try { () throws in
                    let name = try fieldName(name, at: "\(path).field")
                    schedule([(value, "\(path).value")], at: path, scope: scope, build: { .recordAccess($0[0].expression, name) }, on: &tasks)
                    }()
                case .except(let function, let key, let value):
                    schedule([(function, "\(path).function"), (key, "\(path).key"), (value, "\(path).value")], at: path, scope: scope, build: { .except($0[0].expression, $0[1].expression, $0[2].expression) }, on: &tasks)
                case .tupleReplacing(let sequence, let index, let value):
                    try { () throws in
                    schedule([(sequence, "\(path).sequence"), (index, "\(path).index"), (value, "\(path).value")], at: path, scope: scope,
                        build: { .init(operation: .tupleReplacing, children: $0.map(\.expression)) }, on: &tasks)
                    }()
                case .tupleSwapping(let sequence, let first, let second):
                    try { () throws in
                    schedule([(sequence, "\(path).sequence"), (first, "\(path).first"), (second, "\(path).second")], at: path, scope: scope,
                        build: { .init(operation: .tupleSwapping, children: $0.map(\.expression)) }, on: &tasks)
                    }()
                case .caseExpr(let branches, let otherwise):
                    try { () throws in
                    guard branches.isEmpty == false, branches.count.isMultiple(of: 2) else {
                        throw CompilationDiagnostic(
                            code: .invalidFormalDeclaration,
                            stage: .validation,
                            path: path,
                            expected: "at least one complete CASE condition and value pair",
                            actual: branches.isEmpty ? "no CASE branches" : "an unmatched CASE branch",
                            nextSafeAction: "Provide complete condition and value pairs before an optional OTHER expression."
                        )
                    }
                    var children = branches.enumerated().map { ($0.element, "\(path).branch[\($0.offset)]") }
                    if let otherwise { children.append((otherwise, "\(path).otherwise")) }
                    schedule(children, at: path, scope: scope, build: { values in
                        func branch(at index: Int) -> CompiledCaseBranch {
                            .init(condition: values[index].expression, value: values[index + 1].expression)
                        }
                        return .caseExpr(
                            branch(at: 0),
                            stride(from: 2, to: branches.count, by: 2).map { branch(at: $0) },
                            otherwise: otherwise.map { _ in values[branches.count].expression }
                        )
                    }, on: &tasks)
                    }()
                case .setFilter(let domain, let name, let body):
                    try { () throws in
                    let nested = try bind([name], at: "\(path).binder", scope: scope)
                    scheduleBinding(
                        domain,
                        body,
                        binder: try bound(name, in: nested, at: "\(path).binder"),
                        at: path,
                        scope: scope,
                        bodyScope: nested,
                        build: IRExpr.setFilter,
                        on: &tasks
                    )
                    }()
                case .setMap(let body, let name, let domain):
                    try { () throws in
                    let nested = try bind([name], at: "\(path).binder", scope: scope)
                    let binder = try bound(name, in: nested, at: "\(path).binder")
                    schedule(
                        [(body, "\(path).body"), (domain, "\(path).domain")],
                        at: path,
                        scope: scope,
                        childScopes: [nested, scope],
                        build: { .setMap($0[0].expression, binder, $0[1].expression) },
                        on: &tasks
                    )
                    }()
                case .functionLiteral(let domain, let name, let body):
                    try { () throws in
                    let nested = try bind([name], at: "\(path).binder", scope: scope)
                    scheduleBinding(domain, body, binder: try bound(name, in: nested, at: path), at: path, scope: scope, bodyScope: nested, build: IRExpr.functionLiteral, on: &tasks)
                    }()
                case .forAll(let domain, let name, let body):
                    try { () throws in
                    let nested = try bind([name], at: "\(path).binder", scope: scope)
                    scheduleBinding(domain, body, binder: try bound(name, in: nested, at: path), at: path, scope: scope, bodyScope: nested, build: IRExpr.forAll, on: &tasks)
                    }()
                case .exists(let domain, let name, let body):
                    try { () throws in
                    let nested = try bind([name], at: "\(path).binder", scope: scope)
                    scheduleBinding(domain, body, binder: try bound(name, in: nested, at: path), at: path, scope: scope, bodyScope: nested, build: IRExpr.exists, on: &tasks)
                    }()
                case .choose(let domain, let name, let body, let preferredType):
                    try { () throws in
                    let nested = try bind([name], at: "\(path).binder", scope: scope)
                    let resultType: CompiledValueType = switch preferredType?.shape {
                    case .integer: .int
                    case .boolean: .bool
                    case .finite(_, let values): .finite(Set(values.map(CompiledValue.init(formal:))).sorted())
                    default: .unknown
                    }
                    scheduleBinding(domain, body, binder: try bound(name, in: nested, at: path), at: path, scope: scope, bodyScope: nested,
                        build: { .choose($0, $1, $2, preferredType: resultType) }, on: &tasks)
                    }()
                case .foldFunction(let lambda, let initial, let sequence, let direction):
                    try { () throws in
                    if let issue = lambda.sourceIssue {
                        throw issue.compilationDiagnostic(stage: .binding, path: "\(path).operator")
                    }
                    requiredStandardModules.insert(.naturals)
                    guard lambda.parameters.count == 2 else {
                        throw CompiledValueType.diagnostic("fold", "expected two lambda parameters")
                    }
                    let nested = try bind(lambda.parameters, at: "\(path).parameters", scope: scope)
                    let member = try bound(lambda.parameters[0], in: nested, at: path)
                    let accumulator = try bound(lambda.parameters[1], in: nested, at: path)
                    schedule([(lambda.body, "\(path).body"), (initial, "\(path).initial"), (sequence, "\(path).sequence")],
                        at: path, scope: scope, childScopes: [nested, scope, scope], build: { operands in
                            .init(operation: .foldFunction(.init(member: member, accumulator: accumulator, direction: direction,
                                body: operands[0].expression, initial: operands[1].expression, sequence: operands[2].expression)), children: [])
                        }, on: &tasks)
                    }()
                case .operatorApplication(let operation, let arguments):
                    try { () throws in
                    guard operation.arity == arguments.count else {
                        throw invalidOperatorApplication(
                            at: path,
                            expected: "\(operation.arity) formal operator arguments",
                            actual: "\(arguments.count) arguments"
                        )
                    }
                    switch operation {
                    case .lambda(let lambda):
                        if let issue = lambda.sourceIssue {
                            throw issue.compilationDiagnostic(stage: .binding, path: "\(path).operator")
                        }
                        let nested = try bind(lambda.parameters, at: "\(path).operator.parameters", scope: scope)
                        let parameters = try lambda.parameters.map { try bound($0, in: nested, at: path) }
                        let identity = allocateLambda(arity: parameters.count)
                        let valueArguments = try arguments.enumerated().map { index, argument in
                            guard case .value(let value) = argument else {
                                throw invalidOperatorApplication(
                                    at: "\(path).arguments[\(index)]",
                                    expected: "a formal value argument for a lambda",
                                    actual: "a formal operator argument"
                                )
                            }
                            return value
                        }
                        let children = [(lambda.body, "\(path).operator.body")]
                            + indexed(valueArguments, at: "\(path).arguments")
                        tasks.append(.build(childCount: children.count, path: path) { values in
                            guard let body = values.first else { throw Self.invalidTraversal(at: path) }
                            let declaration = Self.lambda(id: identity, parameters: parameters, body: body,
                                enclosingBindings: scope.enclosingBindings)
                            return .init(
                                expression: .operatorApplication(.lambda(identity, arity: parameters.count),
                                    values.dropFirst().map { .value($0.expression) }),
                                operatorReferences: Set(values.flatMap(\.operatorReferences)).union([identity]),
                                bindingReferences: Set(values.flatMap(\.bindingReferences)),
                                declarations: [declaration])
                        })
                        let scopes = [nested] + Array(repeating: scope, count: valueArguments.count)
                        for (index, child) in children.enumerated().reversed() {
                            tasks.append(.expression(child.0, path: child.1, scope: scopes[index]))
                        }
                    case .reference(let name, let arity):
                        let operation = try operatorID(named: name, arity: arity, scope: scope, at: "\(path).operator")
                        let argumentPlans = try arguments.enumerated().map {
                            try formalArgumentPlan(
                                $0.element,
                                scope: scope,
                                at: "\(path).arguments[\($0.offset)]"
                            )
                        }
                        let references = Set([operation]).union(
                            argumentPlans.flatMap(\.operatorReferences)
                        )
                        let formal = formalChildren(arguments: arguments, plans: argumentPlans, scope: scope, at: path)
                        tasks.append(.build(childCount: formal.children.count, path: path) { values in
                            var index = 0
                            var declarations: [CompiledOperatorDefinition] = []
                            let compiledArguments = try argumentPlans.map {
                                try Self.materialize($0.lowering, from: values, index: &index,
                                    declarations: &declarations, at: path)
                            }
                            guard index == values.count else { throw Self.invalidTraversal(at: path) }
                            return .init(
                                expression: .operatorApplication(.reference(operation, arity: compiledArguments.count), compiledArguments),
                                operatorReferences: references.union(values.flatMap(\.operatorReferences)).union(declarations.map(\.id)),
                                bindingReferences: Set(values.flatMap(\.bindingReferences)),
                                declarations: declarations)
                        })
                        for (index, child) in formal.children.enumerated().reversed() {
                            tasks.append(.expression(child.0, path: child.1, scope: formal.scopes[index]))
                        }
                    }
                    }()
                case .recursiveCall(let name, let arguments):
                    try { () throws in
                    let id = try operatorID(named: name, arity: arguments.count, scope: scope, at: path)
                    let isBounded = boundedLocalOperators.contains(id)
                    schedule(
                        indexed(arguments, at: "\(path).arguments"),
                        at: path,
                        scope: scope,
                        operatorReferences: [id],
                        build: {
                            if isBounded, let argument = $0.first {
                                return .init(operation: .functionApply, children: [.operatorReference(id), argument.expression])
                            }
                            return .operatorApplication(.reference(id, arity: $0.count), $0.map { .value($0.expression) })
                        },
                        on: &tasks
                    )
                    }()
                case .letValue(let name, let value, let body), .swiftLetValue(let name, let value, let body):
                    try { () throws in
                    let nested = try bind([name], at: "\(path).binder", scope: scope)
                    let binder = try bound(name, in: nested, at: path)
                    let eager = expression.isSwiftLetValue
                    schedule([(value, "\(path).value"), (body, "\(path).body")], at: path, scope: scope,
                        childScopes: [scope, nested],
                        build: { .letValue(binder, $0[0].expression, $0[1].expression, eager: eager) }, on: &tasks)
                    }()
                case .variantSwitch(let subject, let arms):
                    try { () throws in
                    guard let variant = arms.first?.variant, arms.allSatisfy({ $0.variant == variant }) else {
                        throw diagnostic(path: path, actual: "a switch requires cases from one enum declaration")
                    }
                    var children: [(expression: StateExpr, path: String)] = [(subject, "\(path).subject")]
                    var childScopes = [scope]
                    var binders: [[BinderID?]] = []
                    for (index, arm) in arms.enumerated() {
                        let armPath = "\(path).arms[\(index)]"
                        let names = arm.bindings.compactMap { $0 }
                        let nested = try bind(names, at: "\(armPath).bindings", scope: scope)
                        binders.append(try arm.bindings.map { name in
                            try name.map { try bound($0, in: nested, at: armPath) }
                        })
                        children.append((arm.body, "\(armPath).body"))
                        childScopes.append(nested)
                    }
                    schedule(children, at: path, scope: scope, childScopes: childScopes, build: { results in
                        var loweredArms: [CompiledVariantArm] = []
                        for (index, arm) in arms.enumerated() {
                            loweredArms.append(try .init(declaration: arm.declaration, binders: binders[index],
                                body: results[index + 1].expression))
                        }
                        guard let first = loweredArms.first else { throw Self.invalidTraversal(at: path) }
                        let selection = try CompiledVariantSwitch(variant: variant, subject: results[0].expression,
                            first: first, remaining: Array(loweredArms.dropFirst()))
                        return .init(operation: .variantSwitch(selection), children: [])
                    }, on: &tasks)
                    }()
                case .letIn(let operators, let body):
                    try { () throws in
                    try requireDistinct(operators.map(\.name), at: "\(path).operators")
                    var nested = scope
                    var declarations: [(LocalOperator, OperatorID)] = []
                    for operation in operators {
                        if let issue = operation.sourceIssue {
                            throw issue.compilationDiagnostic(stage: .binding, path: "\(path).\(operation.name)")
                        }
                        try requireDeclarationName(operation.name, kind: "local operator", at: path)
                        let id = allocateOperator(operation.name, arity: operation.parameters.count)
                        if case .some = operation.domain {
                            boundedLocalOperators.insert(id)
                        }
                        nested.operators[operation.name] = id
                        declarations.append((operation, id))
                    }
                    var bindings: [(
                        id: OperatorID,
                        parameters: [BinderID],
                        hasDomain: Bool,
                        eager: Bool
                    )] = []
                    var children: [(expression: StateExpr, path: String)] = []
                    var childScopes: [BindingScope] = []
                    for (operation, id) in declarations {
                        let operationPath = "\(path).\(operation.name)"
                        var parameterScope = try bind(
                            operation.parameters,
                            at: "\(operationPath).parameters",
                            scope: nested
                        )
                        parameterScope.allowsNextState = false
                        let parameters = try operation.parameters.map {
                            try bound($0, in: parameterScope, at: operationPath)
                        }
                        let hasDomain: Bool
                        if let domain = operation.domain {
                            children.append((domain, "\(operationPath).domain"))
                            childScopes.append(nested)
                            hasDomain = true
                        } else {
                            hasDomain = false
                        }
                        children.append((operation.body, "\(operationPath).body"))
                        childScopes.append(parameterScope)
                        bindings.append((id, parameters, hasDomain, operation.evaluatesArgumentsEagerly))
                    }
                    children.append((body, "\(path).body"))
                    childScopes.append(nested)
                    let enclosingBindings = scope.enclosingBindings
                    tasks.append(.build(childCount: children.count, path: path) { plans in
                        var index = 0
                        var declarations: [(
                            id: OperatorID,
                            parameters: [BinderID],
                            domain: IRExpr?,
                            body: IRExpr,
                            references: Set<OperatorID>,
                            captures: Set<BinderID>,
                            eager: Bool
                        )] = []
                        for binding in bindings {
                            let domain: LoweredStateExpression?
                            if binding.hasDomain {
                                domain = plans[index]
                                index += 1
                            } else {
                                domain = nil
                            }
                            let body = plans[index]
                            index += 1
                            declarations.append((
                                binding.id,
                                binding.parameters,
                                domain?.expression,
                                body.expression,
                                body.operatorReferences.union(domain?.operatorReferences ?? []),
                                body.bindingReferences.union(domain?.bindingReferences ?? []).intersection(enclosingBindings),
                                binding.eager
                            ))
                        }
                        guard index == plans.count - 1, let body = plans.last else {
                            throw Self.invalidTraversal(at: path)
                        }
                        let localIDs = Set(declarations.map(\.id))
                        // A local operator is recursive when it is reachable from the operators it references.
                        let numbers = Dictionary(uniqueKeysWithValues: declarations.enumerated().map { ($1.id, $0) })
                        let recursive = Set(try CallCycles(
                            successors: declarations.map { $0.references.compactMap { numbers[$0] }.sorted() }
                        ).recursive.map { declarations[$0].id })
                        var references = body.operatorReferences.subtracting(localIDs)
                        for declaration in declarations {
                            references.formUnion(declaration.references.subtracting(localIDs))
                        }
                        return .init(
                            expression: .letIn(declarations.map(\.id), body.expression),
                            operatorReferences: references,
                            bindingReferences: plans.reduce(into: Set<BinderID>()) { $0.formUnion($1.bindingReferences) },
                            declarations: declarations.map {
                                .init(id: $0.id, parameters: $0.parameters.map { .value($0) }, domain: $0.domain,
                                    body: $0.body, isRecursive: recursive.contains($0.id),
                                    capturedBindings: $0.captures, enclosingBindings: enclosingBindings,
                                    referencedOperators: $0.references, evaluatesArgumentsEagerly: $0.eager)
                            }
                        )
                    })
                    for (index, child) in children.enumerated().reversed() {
                        tasks.append(.expression(
                            child.expression,
                            path: child.path,
                            scope: childScopes[index]
                        ))
                    }
                    }()
                }
            case .build(let childCount, let path, let build):
                guard lowered.count >= childCount else { throw Self.invalidTraversal(at: path) }
                let start = lowered.count - childCount
                let range = start..<lowered.endIndex
                let children = Array(lowered[range])
                lowered.removeSubrange(range)
                let result = try build(children)
                for declaration in result.declarations {
                    operators.register(declaration)
                }
                lowered.append(result)
            }
        }
        guard lowered.count == 1, let root = lowered.first else {
            throw Self.invalidTraversal(at: path)
        }
        return (root.expression, root.operatorReferences)
    }

    private func schedule(
        _ children: [(expression: StateExpr, path: String)],
        at path: String,
        scope: BindingScope,
        childScopes: [BindingScope]? = nil,
        operatorReferences: Set<OperatorID> = [],
        build: @escaping ([LoweredStateExpression]) throws -> IRExpr,
        on tasks: inout [StateLoweringTask]
    ) {
        tasks.append(.build(childCount: children.count, path: path) { children in
            var references = operatorReferences
            var bindings: Set<BinderID> = []
            for child in children {
                references.formUnion(child.operatorReferences)
                bindings.formUnion(child.bindingReferences)
            }
            return .init(
                expression: try build(children),
                operatorReferences: references,
                bindingReferences: bindings
            )
        })
        for (index, child) in children.enumerated().reversed() {
            tasks.append(.expression(
                child.expression,
                path: child.path,
                scope: childScopes?[index] ?? scope
            ))
        }
    }

    private func scheduleUnary(
        _ value: StateExpr,
        at path: String,
        scope: BindingScope,
        operation: CompiledOperation,
        on tasks: inout [StateLoweringTask]
    ) {
        schedule([(value, path)], at: path, scope: scope, build: { .init(operation: operation, children: $0.map(\.expression)) }, on: &tasks)
    }

    private func scheduleBooleanBranch(
        _ source: StateExpr,
        at path: String,
        scope: BindingScope,
        on tasks: inout [StateLoweringTask]
    ) {
        let children: [(expression: StateExpr, path: String)]
        let operation: CompiledOperation
        switch source {
        case .not(let child):
            children = [(child, path)]
            operation = .not
        case .and(let left, let right):
            children = [(left, "\(path).left"), (right, "\(path).right")]
            operation = .and
        case .or(let left, let right):
            children = [(left, "\(path).left"), (right, "\(path).right")]
            operation = .or
        case .ifThenElse(let condition, let yes, let no):
            children = [(condition, "\(path).condition"), (yes, "\(path).then"), (no, "\(path).else")]
            operation = .ifThenElse
        default:
            preconditionFailure("Only Boolean branch constructors use this lowering rule")
        }
        schedule(children, at: path, scope: scope, build: { lowered in
            let operands = lowered.map(\.expression)
            let result = IRExpr(operation: operation, children: operands)
            guard BooleanBranchLoweringContract.matches(source: source,
                loweredOperands: operands, result: result) else {
                throw Self.invalidTraversal(at: path)
            }
            return result
        }, on: &tasks)
    }

    private func scheduleBinary(
        _ lhs: StateExpr,
        _ rhs: StateExpr,
        at path: String,
        scope: BindingScope,
        operation: CompiledOperation,
        on tasks: inout [StateLoweringTask]
    ) {
        schedule(
            [(lhs, "\(path).left"), (rhs, "\(path).right")],
            at: path,
            scope: scope,
            build: { .init(operation: operation, children: $0.map(\.expression)) },
            on: &tasks
        )
    }

    private func scheduleSequenceBinary(
        _ source: StateExpr,
        at path: String,
        scope: BindingScope,
        on tasks: inout [StateLoweringTask]
    ) {
        let children: [(StateExpr, String)]
        let operation: CompiledOperation
        switch source {
        case .tupleAppend(let sequence, let value):
            children = [(sequence, "\(path).left"), (value, "\(path).right")]
            operation = .tupleAppend
        case .tupleConcatenate(let left, let right):
            children = [(left, "\(path).left"), (right, "\(path).right")]
            operation = .tupleConcatenate
        case .tupleRemoving(let sequence, let index):
            children = [(sequence, "\(path).left"), (index, "\(path).right")]
            operation = .tupleRemoving
        case .tuplePrefix(let sequence, let length):
            children = [(sequence, "\(path).left"), (length, "\(path).right")]
            operation = .tuplePrefix
        default:
            preconditionFailure("Only sequence edit constructors use this lowering rule")
        }
        schedule(children, at: path, scope: scope, build: { lowered in
            let operands = lowered.map(\.expression)
            let result = IRExpr(operation: operation, children: operands)
            guard SequenceExpressionLoweringContract.matches(source: source,
                loweredOperands: operands, result: result) else {
                throw Self.invalidTraversal(at: path)
            }
            return result
        }, on: &tasks)
    }

    private func scheduleBinding(
        _ domain: StateExpr,
        _ body: StateExpr,
        binder: BinderID,
        at path: String,
        scope: BindingScope,
        bodyScope: BindingScope,
        build: @escaping (IRExpr, BinderID, IRExpr) -> IRExpr,
        on tasks: inout [StateLoweringTask]
    ) {
        schedule(
            [(domain, "\(path).domain"), (body, "\(path).body")],
            at: path,
            scope: scope,
            childScopes: [scope, bodyScope],
            build: { build($0[0].expression, binder, $0[1].expression) },
            on: &tasks
        )
    }

    private func indexed(_ expressions: [StateExpr], at path: String) -> [(StateExpr, String)] {
        expressions.enumerated().map { ($0.element, "\(path)[\($0.offset)]") }
    }

    private mutating func formalOperatorPlan(
        _ operation: FormalOperator,
        scope: BindingScope,
        at path: String
    ) throws -> (lowering: FormalOperatorLoweringPlan, bodyScope: BindingScope?) {
        switch operation {
        case .reference(let name, let arity):
            return (
                .reference(try operatorID(named: name, arity: arity, scope: scope, at: path), arity: arity),
                nil
            )
        case .lambda(let lambda):
            if let issue = lambda.sourceIssue {
                throw issue.compilationDiagnostic(stage: .binding, path: path)
            }
            let nested = try bind(lambda.parameters, at: "\(path).parameters", scope: scope)
            return (
                .lambda(allocateLambda(arity: lambda.parameters.count),
                    try lambda.parameters.map { try bound($0, in: nested, at: path) }, enclosingBindings: scope.enclosingBindings),
                nested
            )
        }
    }

    private mutating func formalArgumentPlan(
        _ argument: FormalCallArgument,
        scope: BindingScope,
        at path: String
    ) throws -> FormalArgumentBindingPlan {
        switch argument {
        case .value:
            return .init(lowering: .value, bodyScope: nil, operatorReferences: [])
        case .operator(let operation):
            let plan = try formalOperatorPlan(operation, scope: scope, at: path)
            let references: Set<OperatorID>
            switch plan.lowering {
            case .reference(let id, _): references = [id]
            case .lambda: references = []
            }
            return .init(
                lowering: .operator(plan.lowering),
                bodyScope: plan.bodyScope,
                operatorReferences: references
            )
        }
    }

    private func formalChildren(
        arguments: [FormalCallArgument],
        plans: [FormalArgumentBindingPlan],
        scope: BindingScope,
        at path: String
    ) -> (children: [(StateExpr, String)], scopes: [BindingScope]) {
        var children: [(StateExpr, String)] = []
        var scopes: [BindingScope] = []
        for (index, argument) in arguments.enumerated() {
            let argumentPath = "\(path).arguments[\(index)]"
            switch argument {
            case .value(let value):
                children.append((value, argumentPath))
                scopes.append(scope)
            case .operator(.lambda(let lambda)):
                children.append((lambda.body, "\(argumentPath).body"))
                scopes.append(plans[index].bodyScope ?? scope)
            case .operator(.reference): break
            }
        }
        return (children, scopes)
    }

    private static func lambda(
        id: OperatorID, parameters: [BinderID], body: LoweredStateExpression,
        enclosingBindings: Set<BinderID>
    ) -> CompiledOperatorDefinition {
        .init(id: id, parameters: parameters.map { .value($0) }, domain: nil, body: body.expression, isRecursive: false,
            capturedBindings: body.bindingReferences.intersection(enclosingBindings), enclosingBindings: enclosingBindings,
            referencedOperators: body.operatorReferences)
    }

    private static func materialize(
        _ plan: FormalOperatorLoweringPlan,
        from children: [LoweredStateExpression],
        index: inout Int,
        declarations: inout [CompiledOperatorDefinition],
        at path: String
    ) throws -> CompiledFormalOperator {
        switch plan {
        case .reference(let id, let arity): return .reference(id, arity: arity)
        case .lambda(let identity, let parameters, let enclosingBindings):
            declarations.append(lambda(id: identity, parameters: parameters,
                body: try child(from: children, index: &index, at: path), enclosingBindings: enclosingBindings))
            return .lambda(identity, arity: parameters.count)
        }
    }

    private static func materialize(
        _ plan: FormalArgumentLoweringPlan,
        from children: [LoweredStateExpression],
        index: inout Int,
        declarations: inout [CompiledOperatorDefinition],
        at path: String
    ) throws -> CompiledFormalCallArgument {
        switch plan {
        case .value: return .value(try child(from: children, index: &index, at: path).expression)
        case .operator(let operation): return .operator(try materialize(operation, from: children, index: &index, declarations: &declarations, at: path))
        }
    }

    private static func child(
        from children: [LoweredStateExpression],
        index: inout Int,
        at path: String
    ) throws -> LoweredStateExpression {
        guard children.indices.contains(index) else { throw invalidTraversal(at: path) }
        let expression = children[index]
        index += 1
        return expression
    }

    private static func invalidTraversal(at path: String) -> CompilationDiagnostic {
        .init(
            code: .invalidFormalDeclaration,
            stage: .lowering,
            path: path,
            expected: "one compiled expression for each source expression",
            actual: "the lowering traversal produced an inconsistent expression stack",
            nextSafeAction: "Retain the source model and report this compiler defect."
        )
    }

    private mutating func lower(
        _ expression: TemporalCondition<StateExpr>,
        at path: String,
        scope: BindingScope
    ) throws -> TemporalCondition<IRExpr> {
        switch expression {
        case .always(let predicate):
            var transitionScope = scope
            transitionScope.allowsNextState = true
            return .always(try lower(predicate, at: "\(path).body", scope: transitionScope))
        case .eventually(let predicate):
            return .eventually(try lower(predicate, at: "\(path).body", scope: scope))
        case .alwaysEventually(let predicate):
            return .alwaysEventually(try lower(predicate, at: "\(path).body", scope: scope))
        case .eventuallyAlways(let predicate):
            return .eventuallyAlways(try lower(predicate, at: "\(path).body", scope: scope))
        case .leadsTo(let from, let to):
            return .leadsTo(
                try lower(from, at: "\(path).from", scope: scope),
                try lower(to, at: "\(path).to", scope: scope)
            )
        case .all(let conditions):
            return .all(try conditions.enumerated().map {
                try lower($0.element, at: "\(path).all[\($0.offset)]", scope: scope)
            })
        case .conditional(let predicate, let yes, let no):
            return .conditional(try lower(predicate, at: "\(path).condition", scope: scope),
                then: try lower(yes, at: "\(path).then", scope: scope),
                else: try lower(no, at: "\(path).else", scope: scope))
        }
    }

    private mutating func lower(
        _ action: ActionExpr,
        at path: String,
        scope: BindingScope
    ) throws -> IRAction {
        var tasks = [ActionLoweringTask.expression(action, path: path, scope: scope, arm: nil)]
        var lowered: [IRAction] = []
        var nextArm = 0
        // Reserve both siblings before descending. ActionNormalization.complete
        // folds the pending suffix into each definition's body, so rebuilding it
        // tells us whether an unselected write precedes a fork.
        func fork(_ left: ActionExpr, _ right: ActionExpr, scope: BindingScope, at path: String, labels: (String, String),
                  build: @escaping (IRAction, IRAction) -> IRAction) {
            tasks.append(.build(childCount: 2, path: path) { build($0[0], $0[1]) })
            tasks.append(.expression(right, path: "\(path).\(labels.1)", scope: scope, arm: nextArm + 1))
            tasks.append(.expression(left, path: "\(path).\(labels.0)", scope: scope, arm: nextArm))
            nextArm += 2
        }
        while let task = tasks.popLast() {
            switch task {
            case .build(let childCount, let taskPath, let build):
                guard lowered.count >= childCount else { throw Self.invalidTraversal(at: taskPath) }
                let start = lowered.count - childCount
                let children = Array(lowered[start...])
                lowered.removeSubrange(start...)
                lowered.append(try build(children))
            case .expression(let expression, let taskPath, let scope, let arm):
                switch expression {
                case .assign(let target, let value):
                    lowered.append(try .assign(
                        assignmentTarget(target, scope: scope, at: "\(taskPath).assign"),
                        lower(value, at: "\(taskPath).value", scope: scope)
                    ))
                case .unchanged(let target):
                    lowered.append(try .unchanged(assignmentTarget(target, scope: scope, at: "\(taskPath).unchanged")))
                case .authoredGuard(let condition, let offset):
                    lowered.append(try .guard_(lower(condition, at: "\(taskPath).guard", scope: scope).recordingGuard(.authoredArm(offset))))
                case .queueCapacityGuard(let condition):
                    lowered.append(try .guard_(lower(condition, at: "\(taskPath).guard", scope: scope).recordingGuard(.queueCapacity)))
                case .guard_(let condition):
                    lowered.append(try .guard_(lower(condition, at: "\(taskPath).guard", scope: scope)))
                case .existsAction(let name, let set, let body):
                    let nested = try bind([name], at: "\(taskPath).binder", scope: scope)
                    let binder = try bound(name, in: nested, at: taskPath)
                    let compiledSet = try lower(set, at: "\(taskPath).set", scope: scope)
                    tasks.append(.build(childCount: 1, path: taskPath) { .existsAction(binder, compiledSet, $0[0]) })
                    tasks.append(.expression(body, path: "\(taskPath).body", scope: nested, arm: arm))
                case .define(let definition, let value, let body):
                    let name = definition.name
                    let binder = try allocateBinder(name, in: scope, at: "\(taskPath).binder")
                    let target = try definition.writeTarget.map {
                        try assignmentTarget(.named($0), scope: scope, at: "\(taskPath).assign")
                    }
                    var nested = scope
                    nested.bind(name, to: binder)
                    let rhs = try lower(value, at: "\(taskPath).value", scope: scope)
                    tasks.append(.build(childCount: 1, path: taskPath) { children in
                        let resolved = target.map {
                            IRDefinition.write(binder, target: $0, failureArm: nextArm == 0 ? 0 : arm)
                        } ?? .local(binder)
                        return .define(resolved, rhs, children[0])
                    })
                    tasks.append(.expression(body, path: "\(taskPath).body", scope: nested, arm: arm))
                case .ifElse(let condition, let then, let otherwise):
                    let predicate = try lower(condition, at: "\(taskPath).condition", scope: scope)
                    fork(then, otherwise, scope: scope, at: taskPath, labels: ("then", "else")) { .ifElse(predicate, $0, $1) }
                case .and(let lhs, let rhs):
                    tasks.append(.build(childCount: 2, path: taskPath) { .and($0[0], $0[1]) })
                    tasks.append(.expression(rhs, path: "\(taskPath).right", scope: scope, arm: arm))
                    tasks.append(.expression(lhs, path: "\(taskPath).left", scope: scope, arm: arm))
                case .or(let lhs, let rhs):
                    fork(lhs, rhs, scope: scope, at: taskPath, labels: ("left", "right")) { .or($0, $1) }
                }
            }
        }
        guard lowered.count == 1, let expression = lowered.first else {
            throw Self.invalidTraversal(at: path)
        }
        return expression
    }

    /// The value of a closed expression, evaluated with this lowerer's operators. A copy lowers it, so nothing the
    /// expression binds or defines reaches the specification.
    func closedValue(_ expression: StateExpr, at path: String) throws -> TLAValue {
        var scratch = self
        do {
            let lowered = try scratch.lower(expression, at: path, scope: rootScope)
            return try IREvaluator(variableValues: [:], operators: scratch.operators).evaluate(lowered)
                .rendered(using: layout)
        } catch let diagnostic as CompilationDiagnostic {
            throw diagnostic
        } catch {
            throw CompilationDiagnostic(code: .invalidClosedValue, stage: .lowering, path: path,
                expected: "a closed expression with a value", actual: "\(error)",
                nextSafeAction: "Write a value that does not depend on state or on an unbounded set.")
        }
    }

    private mutating func lower(
        _ initialization: VariableInitialization,
        at path: String,
        scope: BindingScope
    ) throws -> CompiledVariableInitialization {
        switch initialization {
        case .value(let value): return .value(.value(.init(formal: value)))
        case .closed(let expression):
            let value = try closedValue(expression, at: path)
            try validateValue(value, at: path)
            return .value(.value(.init(formal: value)))
        case .expression(let expression): return .value(try lower(expression, at: path, scope: scope))
        case .memberOf(.value(.set(let values))) where !values.isEmpty
            && values.allSatisfy({ if case .int = $0 { return true }; return false }):
            // Keep closed Int domains in the same checked initializer plan as literal members.
            let members = StateExpr.setLiteral(values.sorted().map(StateExpr.value))
            return .memberOf(try lower(members, at: path, scope: scope))
        case .memberOf(let set): return .memberOf(try lower(set, at: path, scope: scope))
        }
    }

    private func value(
        named name: String,
        scope: BindingScope,
        at path: String
    ) throws -> IRExpr {
        if let binder = scope.values[name] { return .boundValue(binder) }
        if let variable = layout.variables.first(where: { $0.declaration.name == name })?.id {
            return .stateVariable(variable)
        }
        if let value = constants.first(where: { $0.name == name })?.value {
            return .value(.init(formal: value))
        }
        if formalParameters.contains(name) { return .value(.constant(name)) }
        if incomingModuleParameters.contains(where: { $0.operatorName == name }) {
            return .value(.constant(name))
        }
        if let operation = scope.operators[name] {
            guard operatorArities[operation] == 0 else {
                throw invalidOperatorApplication(
                    at: path,
                    expected: "a zero-arity operator in value position",
                    actual: "operator '\(name)' requires \(operatorArities[operation] ?? 0) arguments"
                )
            }
            return .operatorReference(operation)
        }
        throw CompilationDiagnostic(
            code: knownBinderNames.contains(name) ? .outOfScopeReference : .unknownReference,
            stage: .binding,
            path: path,
            expected: "a declared variable, scoped binder, or linked symbol",
            actual: "unresolved name '\(name)'",
            nextSafeAction: "Use a declaration available in this lexical scope."
        )
    }

    private func variable(named name: String, at path: String) throws -> VariableID {
        guard let variable = layout.variables.first(where: { $0.declaration.name == name })?.id else {
            throw diagnostic(path: path, actual: "unresolved variable '\(name)'")
        }
        return variable
    }

    private func assignmentTarget(
        _ target: ActionTarget,
        scope: BindingScope,
        at path: String
    ) throws -> VariableID {
        switch target {
        case .programCounter:
            guard let variable = layout.programCounterID() else { throw diagnostic(path: path) }
            return variable
        case .procedureStack:
            guard let variable = layout.procedureStackID() else { throw diagnostic(path: path) }
            return variable
        case .named(let name):
            guard scope.values[name] == nil else {
                throw CompilationDiagnostic(
                    code: .assignmentToBinder,
                    stage: .binding,
                    path: path,
                    expected: "an assignable declared state variable",
                    actual: "binder '\(name)'",
                    nextSafeAction: "Assign a declared state variable."
                )
            }
            if let variable = layout.variables.first(where: { $0.declaration.name == name })?.id {
                return variable
            }
            if knownBinderNames.contains(name) {
                throw CompilationDiagnostic(
                    code: .assignmentToBinder,
                    stage: .binding,
                    path: path,
                    expected: "an assignable declared state variable",
                    actual: "binder '\(name)'",
                    nextSafeAction: "Assign a declared state variable."
                )
            }
            throw diagnostic(path: path, actual: "unresolved variable '\(name)'")
        }
    }

    private func action(named name: String, at path: String) throws -> ActionID {
        guard let action = actionDeclarations.entry(named: name)?.id else {
            throw diagnostic(path: path, actual: "unresolved action '\(name)'")
        }
        return action
    }

    private func controlLocation(
        _ reference: ControlLocationReference,
        owner: ControlOwner,
        at path: String
    ) throws -> ControlLocationID {
        let resolvedOwner: ControlOwner
        if reference.sourceName == CompilerControlSymbol.done.rawValue {
            let algorithm: String
            switch owner {
            case .sequential(let name), .process(let name, _, _), .procedure(let name, _), .generated(let name, _):
                algorithm = name
            }
            resolvedOwner = .generated(
                algorithm: algorithm,
                purpose: CompilerControlSymbol.done.rawValue
            )
        } else {
            resolvedOwner = owner
        }
        let location = layout.controlLocations.first {
            $0.owner == resolvedOwner && $0.sourceName == reference.sourceName
        }?.id
        guard let location else {
            throw diagnostic(path: path, actual: "unresolved control location '\(reference.sourceName)'")
        }
        return location
    }

    private func fieldName(_ name: String, at path: String) throws -> String {
        guard isFormalIdentifier(name) else {
            throw CompilationDiagnostic(
                code: .invalidFormalDeclaration,
                stage: .binding,
                path: path,
                expected: "a formal record-field identifier",
                actual: "invalid record field '\(name)'",
                nextSafeAction: "Use an ASCII identifier beginning with a letter or underscore."
            )
        }
        return name
    }

    private func operatorID(
        named name: String,
        arity: Int,
        scope: BindingScope,
        at path: String
    ) throws -> OperatorID {
        guard let operation = scope.operators[name] else {
            throw CompilationDiagnostic(
                code: .unresolvedImportedSymbol,
                stage: .binding,
                path: path,
                expected: "a linked formal operator",
                actual: "unresolved symbol '\(name)'",
                nextSafeAction: "Declare or import the operator before this use."
            )
        }
        guard operatorArities[operation] == arity else {
            throw invalidOperatorApplication(
                at: path,
                expected: "\(operatorArities[operation] ?? 0) formal operator arguments",
                actual: "\(arity) arguments"
            )
        }
        return operation
    }

    private mutating func bind(
        _ names: [String],
        at path: String,
        scope: BindingScope
    ) throws -> BindingScope {
        try requireDistinct(names, at: path)
        var nested = scope
        for name in names {
            let binder = try allocateBinder(name, in: nested, at: path)
            nested.bind(name, to: binder)
        }
        return nested
    }

    private mutating func bind(
        _ parameters: [FormalParameter],
        at path: String,
        scope: BindingScope
    ) throws -> BindingScope {
        try requireDistinct(parameters.map(\.name), at: path)
        var nested = scope
        for parameter in parameters {
            guard isFormalIdentifier(parameter.name) else {
                throw CompilationDiagnostic(
                    code: .invalidFormalDeclaration,
                    stage: .binding,
                    path: path,
                    expected: "a formal parameter identifier",
                    actual: "invalid formal parameter '\(parameter.name)'",
                    nextSafeAction: "Use an ASCII identifier beginning with a letter or underscore."
                )
            }
            switch parameter {
            case .value(let name, _):
                nested.bind(name, to: try allocateBinder(name, in: nested, at: path))
            case .operator(let name, let arity):
                let operation = allocateOperator(name, arity: arity)
                nested.operators[name] = operation
            }
        }
        return nested
    }

    private func compiledParameters(
        _ parameters: [FormalParameter],
        scope: BindingScope,
        at path: String
    ) throws -> [CompiledFormalParameter] {
        try parameters.map { parameter in
            switch parameter {
            case .value(let name, let typeName): return .value(try bound(name, in: scope, at: path), typeName: typeName)
            case .operator(let name, let arity):
                return .operator(try operatorID(named: name, arity: arity, scope: scope, at: path), arity: arity)
            }
        }
    }

    private mutating func allocateBinder(
        _ name: String,
        exactRenderedName: String? = nil,
        in scope: BindingScope,
        at path: String
    ) throws -> BinderID {
        guard isFormalIdentifier(name) else {
            throw CompilationDiagnostic(
                code: .invalidFormalDeclaration,
                stage: .binding,
                path: path,
                expected: "a formal binder identifier",
                actual: "invalid binder '\(name)'",
                nextSafeAction: "Use an ASCII identifier beginning with a letter or underscore."
            )
        }
        let binder = BinderID(ordinal: nextBinderOrdinal)
        nextBinderOrdinal += 1
        knownBinderNames.insert(name)
        var preferredRenderedName = exactRenderedName ?? tlaDeclarationStem(name)
        while isPlusCalDeclarationName(preferredRenderedName) == false {
            preferredRenderedName = "_\(preferredRenderedName)"
        }
        var unavailableNames = reservedRenderedNames.union(tlaPredefinedIdentifierNames)
        unavailableNames.formUnion(layout.parameters.compactMap { binderNames[$0.binder] })
        unavailableNames.formUnion(scope.values.values.compactMap { binderNames[$0] })
        unavailableNames.formUnion(scope.operators.values.compactMap { operatorNames[$0] })
        let renderedName = exactRenderedName == nil
            ? StateExpr.freshBoundName(preferredRenderedName, avoiding: unavailableNames)
            : preferredRenderedName
        binderNames[binder] = renderedName
        return binder
    }

    private mutating func allocateLambda(arity: Int) -> OperatorID {
        let operation = OperatorID(ordinal: nextOperatorOrdinal)
        nextOperatorOrdinal += 1
        operatorArities[operation] = arity
        return operation
    }

    private mutating func allocateOperator(_ name: String, arity: Int) -> OperatorID {
        let operation = OperatorID(ordinal: nextOperatorOrdinal)
        nextOperatorOrdinal += 1
        operatorNames[operation] = name
        operatorArities[operation] = arity
        return operation
    }

    private func bound(_ name: String, in scope: BindingScope, at path: String) throws -> BinderID {
        guard let binder = scope.values[name] else {
            throw diagnostic(path: path, actual: "unresolved binder '\(name)'")
        }
        return binder
    }

    private mutating func validateValue(_ value: TLAValue, at path: String) throws {
        let compiled = CompiledValue(formal: value)
        let names = CompiledValue.modelValueNames(in: [compiled])
        for name in names.subtracting(modelValueNames).sorted() {
            try requireDeclarationName(name, kind: "model value", at: path)
            let isIdentityConstant = constants.contains { $0.name == name && $0.value == .constant(name) }
            guard !reservedRenderedNames.contains(name) || isIdentityConstant else {
                throw CompilationDiagnostic(
                    code: .invalidFormalDeclaration, stage: .binding, path: path,
                    expected: "a model value distinct from module declarations",
                    actual: "model value '\(name)' conflicts with a declared symbol",
                    nextSafeAction: "Rename the model value or the conflicting declaration."
                )
            }
        }
        modelValueNames.formUnion(names)

    }

    private func requireDistinct(_ names: [String], at path: String) throws {
        guard Set(names).count == names.count else {
            throw CompilationDiagnostic(
                code: .duplicateBinder,
                stage: .binding,
                path: path,
                expected: "one declaration for each name",
                actual: "duplicate declarations in \(names)",
                nextSafeAction: "Give each declaration a distinct name."
            )
        }
    }

    private func requireDeclarationName(_ name: String, kind: String, at path: String) throws {
        guard isTLADeclarationName(name) else {
            throw CompilationDiagnostic(
                code: .invalidFormalDeclaration,
                stage: .binding,
                path: path,
                expected: "a formal declaration identifier",
                actual: "invalid \(kind) name '\(name)'",
                nextSafeAction: "Use an ASCII identifier that is not reserved by TLA+."
            )
        }
    }

    private func invalidOperatorApplication(
        at path: String,
        expected: String,
        actual: String
    ) -> CompilationDiagnostic {
        .init(
            code: .invalidFormalOperatorApplication,
            stage: .binding,
            path: path,
            expected: expected,
            actual: actual,
            nextSafeAction: "Use the operator with its declared parameter shape."
        )
    }

    private func diagnostic(path: String, actual: String = "an unresolved compiler identity") -> CompilationDiagnostic {
        .init(
            code: .unknownReference,
            stage: .binding,
            path: path,
            expected: "a resolved compiler identity",
            actual: actual,
            nextSafeAction: "Declare or import the referenced value before this use."
        )
    }
}
