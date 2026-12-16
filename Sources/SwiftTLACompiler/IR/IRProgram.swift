import SwiftTLA
/// Resolved call identities over the checked compiler program.
/// Function identities distinguish specializations of the same formal body.
package struct ResolvedFunctionID: Hashable, Sendable {
    package let ordinal: Int
    package init(ordinal: Int) { self.ordinal = ordinal }
}
package struct ResolvedFunction: Sendable {
    package let parameters: [(binder: BinderID, type: CompiledValueType)]
    package let resultType: CompiledValueType
    package let body: IRExpr
    package let domainGuard: IRExpr?
    package var eagerArgumentCount = 0
}

/// Where a function that is an instance of a local (LET) operator was declared.
package struct LocalFunctionScope: Sendable, Equatable {
    /// The functions whose own definition text holds the LET that declares the operator.
    package let declaringFunctions: Set<ResolvedFunctionID>
    /// How many parameters at the end of the function's list carry the values it captures.
    package let capturedParameterCount: Int
}

package struct ResolvedProjectionPair: Hashable, Sendable {
    package let source: CompiledValueType
    package let target: CompiledValueType
}

package struct IRProgram: Sendable {
    /// The specialized graph and its backend metadata, awaiting publication.
    struct Storage: Sendable {
        let identity: CompilationIdentity
        let moduleMetadata: CompiledModuleMetadata
        let moduleImports: CompiledModuleImports
        let formalModuleReplacements: [CompiledFormalModuleReplacement]
        let requiredStandardModules: Set<StandardModule>
        let layout: DeclTable
        var expressionOutlining = ExpressionOutlining()
        var operatorParameters: OperatorParameterExport?
        var behavior: CompiledBehavior
        let refinements: [CompiledRefinementProgram]
        let generatedRefinements: [CompiledGeneratedModelRefinement]
        let enums: CompiledEnums
        let projections: Set<ResolvedProjectionPair>
        let variableTypes: [VariableID: CompiledValueType]
        let checkingRegisterTypes: [CheckingRegisterID: CompiledValueType]
        let bindingTypes: [BinderID: CompiledValueType]
        let binderNames: [BinderID: String]
        let functions: [ResolvedFunction]
        var authoredFunctionNames: [ResolvedFunctionID: String] = [:]
        var localFunctionNames: [ResolvedFunctionID: String] = [:]
        var localFunctionScopes: [ResolvedFunctionID: LocalFunctionScope] = [:]
        var importedFunctionDefinitions: [ResolvedFunctionID: ImportedDefinition] = [:]
        var specializedFunctionNames: [ResolvedFunctionID: String] = [:]
        var plusCalDefineFunctions: Set<ResolvedFunctionID> = []
        var importedInstances: [ModuleInstanceID: ImportedInstance] = [:]
        var authoredAlgorithm: CompiledAuthoredPlusCalAlgorithmPlan?
    }

    private let storage: Storage

    init(sealing storage: Storage) throws {
        self.storage = storage
        // A checked call can still have no specialized target. Validate the graph that both emitters will actually see.
        // [Counterexample](../../../Documentation/CompilerSafeguards.md#the-type-checker-already-checked-this-program)
        try validateResolution()
        try validateInitializationDependencies()
        try validateDomains()
        try validatePostconditions()
    }

    package var identity: CompilationIdentity { storage.identity }
    var moduleMetadata: CompiledModuleMetadata { storage.moduleMetadata }
    var moduleImports: CompiledModuleImports { storage.moduleImports }
    var formalModuleReplacements: [CompiledFormalModuleReplacement] { storage.formalModuleReplacements }
    var requiredStandardModules: Set<StandardModule> { storage.requiredStandardModules }
    package var layout: DeclTable { storage.layout }
    package var expressionOutlining: ExpressionOutlining { storage.expressionOutlining }
    /// How the export writes definitions with operator parameters, when every higher-order function fits.
    var operatorParameters: OperatorParameterExport? { storage.operatorParameters }
    package var behavior: CompiledBehavior { storage.behavior }
    package var refinements: [CompiledRefinementProgram] { storage.refinements }
    package var generatedRefinements: [CompiledGeneratedModelRefinement] { storage.generatedRefinements }
    package var enums: CompiledEnums { storage.enums }
    /// Implicit conversions required by this program, including their components.
    package var projections: Set<ResolvedProjectionPair> { storage.projections }
    package var variableTypes: [VariableID: CompiledValueType] { storage.variableTypes }
    package var checkingRegisterTypes: [CheckingRegisterID: CompiledValueType] { storage.checkingRegisterTypes }
    package var bindingTypes: [BinderID: CompiledValueType] { storage.bindingTypes }
    package var binderNames: [BinderID: String] { storage.binderNames }
    package var functions: [ResolvedFunction] { storage.functions }
    /// The author's operator name for each function that is an instance of one of this module's own definitions.
    /// A function without an entry is exported under a generated name. Instances of one definition share a name;
    /// `exportedFunctions` decides whether the export can write them as one definition.
    package var authoredFunctionNames: [ResolvedFunctionID: String] { storage.authoredFunctionNames }
    /// The author's name of each function that is an instance of a local (LET) operator of this module.
    /// The export uses it only where the name is free in the whole module.
    package var localFunctionNames: [ResolvedFunctionID: String] { storage.localFunctionNames }
    /// For each function in `localFunctionNames`, the functions whose definition declares its LET and the number
    /// of its parameters, at the end, that carry captured values. The export uses it to keep a LET in place.
    package var localFunctionScopes: [ResolvedFunctionID: LocalFunctionScope] { storage.localFunctionScopes }
    /// For each function that is the root's typed copy of an imported operator, that operator. The export calls
    /// the operator by name where the copy's text is the operator's own.
    var importedFunctionDefinitions: [ResolvedFunctionID: ImportedDefinition] { storage.importedFunctionDefinitions }
    /// The operator's name for each function that is the root's copy of an imported operator. The export writes
    /// a copy that it does not call by its own name under this name, with a numeric suffix where it is taken.
    var specializedFunctionNames: [ResolvedFunctionID: String] { storage.specializedFunctionNames }
    /// The instances of the definitions that the author placed in the PlusCal `define` section.
    var plusCalDefineFunctions: Set<ResolvedFunctionID> { storage.plusCalDefineFunctions }
    /// The named instances whose `INSTANCE` line the export can write.
    var importedInstances: [ModuleInstanceID: ImportedInstance] { storage.importedInstances }
    var authoredAlgorithm: CompiledAuthoredPlusCalAlgorithmPlan? { storage.authoredAlgorithm }

    package var symmetryNames: [String] { moduleMetadata.symmetrySets.map(\.variableName) }
    package var moduleName: String { moduleMetadata.name }
    package func canProject(source: CompiledValueType, to target: CompiledValueType) -> Bool {
        source == target || projections.contains(.init(source: source, target: target))
    }

    /// The model's key type parameters that its state or configuration holds, in name order.
    package var typeParameters: [String] {
        var names: Set<String> = []
        var pending = Array(variableTypes.values) + Array(bindingTypes.values)
        while let type = pending.popLast() {
            if case .parameter(let name) = type { names.insert(name) }
            pending.append(contentsOf: type.components)
        }
        return names.sorted()
    }

    package subscript(_ id: ResolvedFunctionID) -> ResolvedFunction { functions[id.ordinal] }
    package subscript(_ id: ActionID) -> CompiledAction { behavior.actions[id.ordinal] }

    /// Return the selected read only if its checked representation yields the same formal integer.
    package func integerReadComputation(_ rhs: IRExpr) -> IRExpr? {
        guard rhs.resultType == .int else { return nil }
        let read: IRExpr
        if rhs.operation == .convert {
            guard let child = enums.integerProjectionInput(rhs),
                  canProject(source: child.resultType, to: rhs.resultType) else { return nil }
            read = child
        } else {
            read = rhs
        }
        guard read.children.isEmpty else { return nil }
        let stored: CompiledValueType?
        switch read.operation {
        case .stateVariable(let id): stored = variableTypes[id]
        case .boundValue(let id): stored = bindingTypes[id]
        default: return nil
        }
        return stored == read.resultType ? read : nil
    }

    /// Whether the action's additions report an overflow at the failing assignment.
    package func requiresOrderedIntOutput(_ action: ActionID) -> Bool {
        moduleMetadata.orderedIntActionNames.contains(layout.actions[action.ordinal].declaration.name)
    }

    package func requireImmutableDomain(_ domain: IRExpr, path: String) throws {
        var pending = [domain]
        var visited: Set<IRExpr> = []
        var visitedFunctions: Set<ResolvedFunctionID> = []
        while let expression = pending.popLast() {
            guard visited.insert(expression).inserted else { continue }
            switch expression.operation {
            case .stateVariable, .enabledAction, .controlLocation, .checkingRegister, .setCheckingRegister, .checkingLevel, .checkingDiameter:
                throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .lowering,
                    path: path, expected: "an immutable domain independent of machine state",
                    actual: expression.operation.diagnosticName,
                    nextSafeAction: "Define the legal domain using values or model parameters, not state or enabled actions.")
            case .call(let id) where visitedFunctions.insert(id).inserted:
                pending.append(self[id].body)
                if let guardExpression = self[id].domainGuard { pending.append(guardExpression) }
            default: break
            }
            pending.append(contentsOf: expression.children)
        }
    }

    private func validateDomains() throws {
        for register in layout.checkingRegisters {
            guard let initial = behavior.checkingRegisterInitializations[register.id] else {
                throw Self.incompleteResolution("checkingRegisters.\(register.reference.name)", "missing resolved initializer")
            }
            try requireImmutableDomain(initial,
                path: "checkingRegisters.\(register.reference.name).initial at \(register.reference.sourceSpan)")
        }
        for parameter in layout.parameters {
            guard let domain = behavior.parameterDomains[parameter.binder] else {
                throw Self.incompleteResolution("parameters.\(parameter.reference.name)", "missing resolved domain")
            }
            try requireImmutableDomain(domain,
                path: "parameters.\(parameter.reference.name).domain at \(parameter.reference.sourceSpan)")
        }
        for property in behavior.temporalProperties {
            for binding in property.bindings {
                try requireImmutableDomain(binding.domain,
                    path: "temporalProperties.\(property.name).bindings.\(binding.sourceName)")
            }
        }
        for action in behavior.actions {
            for binding in action.bindings {
                try requireImmutableDomain(binding.domain,
                    path: "actions.\(layout.actions[action.id.ordinal].declaration.name).bindings.\(binding.sourceName).domain")
            }
        }
        for refinement in generatedRefinements {
            for parameter in refinement.parameters {
                try requireImmutableDomain(parameter.value.expression,
                    path: "generatedModelInstances.\(refinement.instanceName).bindings.\(parameter.fieldName)")
            }
        }
    }

    private func validatePostconditions() throws {
        for postcondition in behavior.validationPostconditions {
            var pending = [postcondition.expression]
            var visitedFunctions: Set<ResolvedFunctionID> = []
            while let current = pending.popLast() {
                switch current.operation {
                case .stateVariable, .checkingLevel, .checkingRegister, .setCheckingRegister,
                     .enabledAction, .nextState, .stutteringStep:
                    throw CompiledValueType.diagnostic("postconditions.\(postcondition.name)",
                        "A postcondition cannot read model state or a state-level checking value.")
                case .call(let id) where visitedFunctions.insert(id).inserted:
                    pending.append(self[id].body)
                    if let guardExpression = self[id].domainGuard { pending.append(guardExpression) }
                default: break
                }
                pending.append(contentsOf: current.children)
            }
        }
    }
}

/// An abstract native program and its state mapping, checked in the concrete program's scope.
package struct CompiledRefinementProgram: Sendable {
    package let id: PropertyID
    package let name: String
    let instance: ModuleInstanceID
    let `operator`: RefinementDecl.Operator
    package let abstract: IRProgram
    package let variableMappings: [CompiledStateQuery]
}

extension IRProgram {
    private static func incompleteResolution(_ path: String, _ detail: String) -> CompilationDiagnostic {
        CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
            path: path, expected: "specialized operands and references in this program", actual: detail,
            nextSafeAction: "Report this compiler resolution failure.")
    }

    private func validateResolution() throws {
        try validateCatalogs()
        var pending = resolvedExpressionRoots()
        try appendActionExpressions(to: &pending)
        if let plan = authoredAlgorithm { try appendAuthoredPlanExpressions(plan, to: &pending) }
        for (index, function) in functions.enumerated() {
            for (offset, parameter) in function.parameters.enumerated() where !parameter.type.resolved {
                throw CompiledValueType.unresolvedDiagnostic(parameter.type, at: "function[\(index)].parameter[\(offset)]")
            }
            guard function.resultType.resolved else {
                throw CompiledValueType.unresolvedDiagnostic(function.resultType, at: "function[\(index)].result")
            }
            pending.append(function.body)
            if let domainGuard = function.domainGuard { pending.append(domainGuard) }
        }
        let locations = Set(layout.controlLocations.map(\.id))
        var visited: Set<IRExpr> = []
        while let expression = pending.popLast() {
            guard visited.insert(expression).inserted else { continue }
            try validateResolvedExpression(expression, locations: locations)
            pending.append(contentsOf: expression.children)
        }
    }

    private func validateCatalogs() throws {
        guard layout.actions.count == behavior.actions.count,
              zip(layout.actions, behavior.actions).enumerated().allSatisfy({ index, pair in
                  pair.0.id == pair.1.id && pair.1.id.ordinal == index
              }) else {
            throw Self.incompleteResolution("actions", "action catalog and definitions have different identities or order")
        }
        guard behavior.enabledActionIndices.allSatisfy(behavior.actions.indices.contains),
              behavior.enabledActionDependencies.allSatisfy({ dependency in
                  behavior.actions.indices.contains(dependency.key.ordinal)
                      && dependency.value.allSatisfy { behavior.actions.indices.contains($0.ordinal) }
              }) else {
            throw Self.incompleteResolution("actions.enabledness", "enabledness references an action outside this program")
        }
        guard Set(variableTypes.keys).isSubset(of: Set(layout.variables.map(\.id))) else {
            throw Self.incompleteResolution("variables", "type table refers to a state declaration outside this program")
        }
        for variable in layout.variables {
            let type = variableTypes[variable.id] ?? .unknown
            guard type.resolved else {
                throw CompiledValueType.unresolvedDiagnostic(type, at: "variables.\(variable.declaration.name)")
            }
        }
        for (id, scope) in localFunctionScopes.sorted(by: { $0.key.ordinal < $1.key.ordinal }) {
            let path = "function[\(id.ordinal)].localScope"
            guard functions.indices.contains(id.ordinal) else {
                throw Self.incompleteResolution(path, "no resolved declaration for the local scope")
            }
            let parameterCount = self[id].parameters.count
            guard (0...parameterCount).contains(scope.capturedParameterCount) else {
                throw Self.incompleteResolution(path,
                    "capture count \(scope.capturedParameterCount) is outside 0...\(parameterCount)")
            }
        }
    }

    private func resolvedExpressionRoots() -> [IRExpr] {
        var roots = Array(behavior.parameterDomains.values)
        roots.append(contentsOf: behavior.checkingRegisterInitializations.values)
        roots += behavior.initializations.map { entry in
            switch entry.initialization {
            case .value(let value), .memberOf(let value): value
            }
        }
        roots += (behavior.invariants + behavior.reachabilityProperties).map(\.predicate.expression)
        for property in behavior.temporalProperties {
            roots += property.expression.predicates.map(\.expression)
            roots += property.bindings.map(\.domain)
        }
        for fairness in behavior.fairness + behavior.fairnessProfiles.flatMap(\.fairness) {
            roots += [fairness.projection, fairness.preserved].compactMap { $0 }
        }
        roots += [behavior.constraint, behavior.actionConstraint, behavior.assume].compactMap { $0?.expression }
        for scenario in behavior.validationScenarios { roots.append(contentsOf: scenario.bindings.values) }
        roots += behavior.validationViews.map(\.expression)
        roots += behavior.validationPostconditions.map(\.expression)
        roots += formalModuleReplacements.map(\.expression)
        roots += refinements.flatMap { $0.variableMappings.map(\.expression) }
        roots += generatedRefinements.flatMap { ($0.parameters + $0.state).map(\.value.expression) }
        return roots
    }

    private func appendActionExpressions(to roots: inout [IRExpr]) throws {
        let variables = Set(layout.variables.map(\.id))
        for action in behavior.actions {
            let path = "actions.\(layout.actions[action.id.ordinal].declaration.name).body"
            try action.body.verifyBranchwiseContinuation(at: path)
            roots += action.bindings.map(\.domain)
            var pending = [action.body]
            while let part = pending.popLast() {
                switch part {
                case .assign(let target, _), .unchanged(let target):
                    guard variables.contains(target) else {
                        throw Self.incompleteResolution(path, "no state declaration for destination \(target.ordinal)")
                    }
                    if case .assign(_, let value) = part { roots.append(value) }
                case .guard_(let test): roots.append(test)
                case .define(let binder, let value, let continuation), .existsAction(let binder, let value, let continuation):
                    guard binderNames[binder] != nil else {
                        throw Self.incompleteResolution(path, "no declaration for binder \(binder.ordinal)")
                    }
                    roots.append(value)
                    pending.append(continuation)
                case .ifElse(let test, let yes, let no):
                    roots.append(test)
                    pending.append(contentsOf: [no, yes])
                case .and(let left, let right), .or(let left, let right):
                    pending.append(contentsOf: [right, left])
                }
            }
        }
    }

    private func validateResolvedExpression(_ expression: IRExpr, locations: Set<ControlLocationID>) throws {
        try expression.validateOperandArity()
        for type in [expression.resultType, expression.computationType] where !type.resolved {
            throw CompiledValueType.unresolvedDiagnostic(type, at: "expression.\(expression.operation.diagnosticName)")
        }
        switch expression.operation {
        case .call(let id):
            guard functions.indices.contains(id.ordinal) else {
                throw CompiledValueType.diagnostic("call[\(id.ordinal)]", "no resolved declaration for the call")
            }
            let expected = functions[id.ordinal].parameters.count
            guard expression.children.count == expected else {
                throw CompiledValueType.diagnostic("call[\(id.ordinal)]", "expected \(expected) operands, found \(expression.children.count)")
            }
        case .stateVariable(let id) where variableTypes[id] == nil:
            throw Self.incompleteResolution("expression.variable[\(id.ordinal)]", "no state declaration for the read")
        case .boundValue(let id) where binderNames[id] == nil:
            throw Self.incompleteResolution("expression.binder[\(id.ordinal)]", "no declaration for the resolved binder")
        case .checkingRegister(let id) where checkingRegisterTypes[id] == nil,
             .setCheckingRegister(let id) where checkingRegisterTypes[id] == nil:
            throw Self.incompleteResolution("expression.checkingRegister[\(id.ordinal)]", "no checking register for the operation")
        case .controlLocation(let id) where !locations.contains(id), .value(.controlLocation(let id)) where !locations.contains(id):
            throw Self.incompleteResolution("expression.controlLocation[\(id.ordinal)]", "no resolved control location")
        case .enabledAction(let id) where !behavior.actions.indices.contains(id.ordinal):
            throw Self.incompleteResolution("expression.enabledAction[\(id.ordinal)]", "no resolved action for enabledness")
        case .checkedCall, .operatorReference, .operatorApplication, .letIn:
            throw Self.incompleteResolution("expression.\(expression.operation.diagnosticName)", "unresolved formal operation after specialization")
        default: break
        }
    }

    private func appendAuthoredPlanExpressions(_ plan: CompiledAuthoredPlusCalAlgorithmPlan, to roots: inout [IRExpr]) throws {
        let locals = plan.shared + plan.processes.flatMap(\.locals) + plan.procedures.flatMap(\.locals)
        for local in locals {
            switch local.initialization {
            case .expression(let value), .memberOf(let value): roots.append(value)
            }
        }
        func appendAssignment(_ location: CompiledAuthoredPlusCalLValue, value: IRExpr, path: String) throws {
            roots.append(value)
            var target = location
            while true {
                switch target {
                case .root(let variable):
                    guard variableTypes[variable] != nil else {
                        throw Self.incompleteResolution(path, "no state declaration for destination \(variable.ordinal)")
                    }
                    return
                case .field(let base, _): target = base
                case .function(let base, let key), .element(let base, let key):
                    roots.append(key)
                    target = base
                }
            }
        }
        let terminal = ControlOwner.generated(algorithm: plan.algorithmName, purpose: CompilerControlSymbol.done.rawValue)
        func validate(_ steps: [CompiledAuthoredPlusCalStep], owner: ControlOwner, path: String) throws {
            for step in steps {
                guard layout.controlLocation(step.label)?.owner == owner else {
                    throw Self.incompleteResolution(path, "step \(step.label.ordinal) belongs to a different or missing control owner")
                }
                if let condition = step.loopCondition { roots.append(condition) }
                var pending = step.statements
                while let statement = pending.popLast() {
                    switch statement {
                    case .goto(let id):
                        guard let destination = layout.controlLocation(id),
                              destination.owner == owner || destination.owner == terminal else {
                            throw Self.incompleteResolution(path, "exit \(id.ordinal) belongs to a different or missing control owner")
                        }
                    case .call(let id, let arguments):
                        guard let procedure = plan.procedures.first(where: { $0.id == id }),
                              procedure.parameters.count == arguments.count else {
                            throw Self.incompleteResolution(path, "call \(id.ordinal) has no matching procedure signature")
                        }
                        roots.append(contentsOf: arguments)
                    case .letBinding(_, let value, let body), .with(_, let value, let body):
                        roots.append(value)
                        pending.append(contentsOf: body)
                    case .ifElse(let condition, let yes, let no):
                        roots.append(condition)
                        pending.append(contentsOf: no)
                        pending.append(contentsOf: yes)
                    case .either(let yes, let no):
                        pending.append(contentsOf: no)
                        pending.append(contentsOf: yes)
                    case .when(let condition), .assert(let condition): roots.append(condition)
                    case .set(let target, let value): try appendAssignment(target, value: value, path: path)
                    case .parallel(let assignments):
                        for write in assignments { try appendAssignment(write.target, value: write.value, path: path) }
                    case .return, .skip: break
                    }
                }
            }
        }
        try validate(plan.sequentialSteps, owner: .sequential(algorithm: plan.algorithmName), path: "authoredPlusCal.sequentialSteps")
        for (index, process) in plan.processes.enumerated() {
            roots.append(process.domain)
            if let fixed = process.fixedID { roots.append(fixed) }
            try validate(process.steps, owner: .process(algorithm: plan.algorithmName, ordinal: index, typeName: process.swiftType),
                path: "authoredPlusCal.processes[\(index)]")
        }
        for procedure in plan.procedures {
            guard let declaration = layout.procedure(procedure.id), declaration.algorithm == plan.algorithmName else {
                throw Self.incompleteResolution("authoredPlusCal.procedures", "no local procedure declaration for \(procedure.id.ordinal)")
            }
            try validate(procedure.steps, owner: .procedure(algorithm: plan.algorithmName, name: declaration.name),
                path: "authoredPlusCal.procedures[\(procedure.id.ordinal)]")
        }
    }
}
