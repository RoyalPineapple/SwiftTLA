import SwiftTLA
/// Resolved call identities over the checked compiler program.
/// Function identities distinguish specializations of the same formal body.
package struct ResolvedFunctionID: Hashable, Sendable {
    package let ordinal: Int
    package init(ordinal: Int) { self.ordinal = ordinal }
}

struct ResolvedFunctionSignature: Sendable {
    typealias Parameter = (binder: BinderID, type: CompiledValueType)

    struct Capture: Sendable {
        /// A callback path distinguishes a callback's closed-over value from
        /// a capture of the same binder in the function forwarding that callback.
        struct Origin: Hashable, Sendable {
            var callbacks: [OperatorID]
            let binder: BinderID
        }

        let origin: Origin
        let parameter: Parameter
    }

    struct Arguments {
        let formals: ArraySlice<IRExpr>
        let lexicalCaptures: ArraySlice<IRExpr>
        let callbackCaptures: ArraySlice<IRExpr>
    }

    let formals: [Parameter]
    let lexicalCaptures: [Capture]
    let callbackCaptures: [Capture]
    let evaluatesFormalsEagerly: Bool

    init(formals: [Parameter], captures: [Capture] = [], evaluatesFormalsEagerly: Bool = false) {
        self.formals = formals
        lexicalCaptures = captures.filter { $0.origin.callbacks.isEmpty }
        callbackCaptures = captures.filter { !$0.origin.callbacks.isEmpty }
        self.evaluatesFormalsEagerly = evaluatesFormalsEagerly
    }

    var captures: [Capture] { lexicalCaptures + callbackCaptures }
    var parameters: [Parameter] {
        guard !lexicalCaptures.isEmpty || !callbackCaptures.isEmpty else { return formals }
        var parameters = formals
        parameters.reserveCapacity(formals.count + lexicalCaptures.count + callbackCaptures.count)
        parameters.append(contentsOf: lexicalCaptures.lazy.map(\.parameter))
        parameters.append(contentsOf: callbackCaptures.lazy.map(\.parameter))
        return parameters
    }

    func call(_ id: ResolvedFunctionID, resultType: CompiledValueType, formals arguments: [IRExpr],
              argumentForCapture: (Capture) throws -> IRExpr) throws -> IRExpr {
        try Self.requireArity(of: arguments, expected: formals.count, for: id)
        let actuals = try arguments + captures.map(argumentForCapture)
        return .init(operation: .call(id), resultType: resultType, children: actuals)
    }

    /// Partition the flattened call operands by their roles at the backend boundary.
    func arguments(_ operands: [IRExpr], for id: ResolvedFunctionID) throws -> Arguments {
        let captureEnd = formals.count + lexicalCaptures.count
        try Self.requireArity(of: operands, expected: captureEnd + callbackCaptures.count, for: id)
        return .init(formals: operands[..<formals.count],
                     lexicalCaptures: operands[formals.count..<captureEnd], callbackCaptures: operands[captureEnd...])
    }

    private static func requireArity(of operands: [IRExpr], expected: Int, for id: ResolvedFunctionID) throws {
        guard operands.count == expected else {
            throw CompiledValueType.diagnostic("call[\(id.ordinal)]", "expected \(expected) operands, found \(operands.count)")
        }
    }
}

package struct ResolvedFunction: Sendable {
    let signature: ResolvedFunctionSignature
    package let resultType: CompiledValueType
    package let body: IRExpr
    package let domainGuard: IRExpr?

    package var parameters: [(binder: BinderID, type: CompiledValueType)] { signature.parameters }
    package var eagerArgumentCount: Int { signature.evaluatesFormalsEagerly ? signature.formals.count : 0 }
}

/// Where a function that is an instance of a local (LET) operator was declared.
package struct LocalFunctionScope: Sendable, Equatable {
    /// The functions whose own definition text holds the LET that declares the operator.
    package let declaringFunctions: Set<ResolvedFunctionID>
}

package struct ResolvedProjectionPair: Hashable, Sendable {
    package let source: CompiledValueType
    package let target: CompiledValueType
}

/// How a value enters a union. A finite type whose members enter different alternatives has one conversion
/// for each member, recorded from the type that holds that member alone.
package enum ResolvedUnionInjection: Equatable, Sendable {
    case alternative(Int)
    case members
}

package enum ResolvedReadProjection: Equatable, Sendable {
    case rejected
    case standard
    case union(ResolvedUnionInjection)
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
        var projections: [ResolvedProjectionPair: ResolvedReadProjection]
        var checkedProjectionRoutes = CheckedProjectionRoutes()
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
        // [Compiler invariants](../README.md#program-publication)
        try validateProjections()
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
    package var projections: [ResolvedProjectionPair: ResolvedReadProjection] { storage.projections }
    var checkedProjectionRoutes: CheckedProjectionRoutes { storage.checkedProjectionRoutes }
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
        resolvedProjection(source: source, to: target) != .rejected
    }

    func resolvedProjection(source: CompiledValueType, to target: CompiledValueType) -> ResolvedReadProjection {
        source == target ? .standard : projections[.init(source: source, target: target)] ?? .rejected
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

    private func requireImmutableDomain(_ domain: IRExpr, path: String) throws {
        _ = try containsExpression(in: [domain], followingCalls: true) { expression in
            switch expression.operation {
            case .stateVariable, .enabledAction, .controlLocation, .checkingRegister, .setCheckingRegister, .checkingLevel, .checkingDiameter:
                throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .lowering,
                    path: path, expected: "an immutable domain independent of machine state",
                    actual: expression.operation.diagnosticName,
                    nextSafeAction: "Define the legal domain using values or model parameters, not state or enabled actions.")
            default: return false
            }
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
                    path: "actions.\(action.declaration.name).bindings.\(binding.sourceName).domain")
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
            _ = try containsExpression(in: [postcondition.expression], followingCalls: true) { current in
                switch current.operation {
                case .stateVariable, .checkingLevel, .checkingRegister, .setCheckingRegister,
                     .enabledAction, .nextState, .stutteringStep:
                    throw CompiledValueType.diagnostic("postconditions.\(postcondition.name)",
                        "A postcondition cannot read model state or a state-level checking value.")
                default: return false
                }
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
    package private(set) var variableMappings: [BoundRefinementVariable]

    init(source: CompiledRefinement, abstract: IRProgram) throws {
        guard source.abstract.identity == abstract.identity else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .binding,
                path: "refinements.\(source.name).mappings", expected: "the mapped abstract module",
                actual: "a different abstract program", nextSafeAction: "Compile the abstract module with its original configuration.")
        }
        id = source.id
        name = source.name
        instance = source.instance
        self.operator = source.operator
        self.abstract = abstract
        variableMappings = source.variableMappings
    }

    func mapQueries(_ transform: (CompiledVariableLayout, IRExpr) throws -> IRExpr) rethrows -> Self {
        var result = self
        result.variableMappings = try variableMappings.map { binding in
            try binding.map { try transform(binding.target, $0) }
        }
        return result
    }
}

extension IRProgram {
    private static func incompleteResolution(_ path: String, _ detail: String) -> CompilationDiagnostic {
        CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
            path: path, expected: "specialized operands and references in this program", actual: detail,
            nextSafeAction: "Report this compiler resolution failure.")
    }

    private func validateResolution() throws {
        try validateCatalogs()
        var pending: [IRExpr] = []
        let variables = Set(layout.variables.map(\.id))
        try visitExpressionRoots(observe: { node, scope in
            try validateStructuralNode(node, in: scope, variables: variables)
        }) { expression, _, _ in pending.append(expression) }
        for (index, function) in functions.enumerated() {
            for (offset, parameter) in function.parameters.enumerated() where !parameter.type.resolved {
                throw CompiledValueType.unresolvedDiagnostic(parameter.type, at: "function[\(index)].parameter[\(offset)]")
            }
            guard function.resultType.resolved else {
                throw CompiledValueType.unresolvedDiagnostic(function.resultType, at: "function[\(index)].result")
            }
        }
        let locations = Set(layout.controlLocations.map(\.id))
        _ = try containsExpression(in: pending) { expression in
            try validateResolvedExpression(expression, locations: locations)
            return false
        }
        for refinement in refinements {
            for mapping in refinement.variableMappings {
                // A mapped record can keep its own declared type, so the two types agree when merging adds nothing.
                let type = mapping.query.expression.resultType
                if let expected = refinement.abstract.variableTypes[mapping.target.id],
                   (try? CompiledValueType.merge(type, expected)) == type { continue }
                throw Self.incompleteResolution("refinements.\(refinement.name).mappings.\(mapping.target.declaration.name)",
                    "the mapped value does not have the type of the abstract variable")
            }
        }
    }

    private func validateCatalogs() throws {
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
        for id in localFunctionScopes.keys.sorted(by: { $0.ordinal < $1.ordinal }) {
            let path = "function[\(id.ordinal)].localScope"
            guard functions.indices.contains(id.ordinal) else {
                throw Self.incompleteResolution(path, "no resolved declaration for the local scope")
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
            _ = try functions[id.ordinal].signature.arguments(expression.children, for: id)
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
        case .variantSwitch(let selection):
            try selection.validateSubject(selection.subject.resultType, in: enums)
            for binder in selection.boundBinders where binderNames[binder] == nil {
                throw Self.incompleteResolution("expression.binder[\(binder.ordinal)]", "no declaration for the resolved binder")
            }
        case .convert where !canProject(source: expression.children[0].resultType, to: expression.resultType):
            throw Self.invalidConversion(from: expression.children[0].resultType, to: expression.resultType)
        case .assertView:
            let source = expression.children[0].resultType
            if source.unionAlternatives == nil, expression.resultType.unionAlternatives != nil, source != expression.resultType {
                _ = try unionInjection(from: source, to: expression.resultType)
            }
        case .checkedCall, .operatorReference, .operatorApplication, .letIn:
            throw Self.incompleteResolution("expression.\(expression.operation.diagnosticName)", "unresolved formal operation after specialization")
        default: break
        }
    }

    private func validateStructuralNode(
        _ node: IRStructuralNode, in scope: IRStructuralScope, variables: Set<VariableID>
    ) throws {
        switch node {
        case .action(let action):
            try action.body.verifyBranchwiseContinuation(at: actionBodyPath(action.id))
        case .actionDestination(let target):
            guard variables.contains(target) else {
                throw Self.incompleteResolution(actionBodyPath(scope),
                    "no state declaration for destination \(target.ordinal)")
            }
        case .actionBinder(let binder):
            guard binderNames[binder] != nil else {
                throw Self.incompleteResolution(actionBodyPath(scope), "no declaration for binder \(binder.ordinal)")
            }
        case .plusCalProcedure(let id):
            guard let declaration = layout.procedure(id), declaration.algorithm == authoredAlgorithm?.algorithmName else {
                throw Self.incompleteResolution("authoredPlusCal.procedures", "no local procedure declaration for \(id.ordinal)")
            }
        case .plusCalDestination(let target):
            guard variableTypes[target] != nil else {
                throw Self.incompleteResolution(plusCalPath(scope), "no state declaration for destination \(target.ordinal)")
            }
        case .plusCalStep(let label):
            guard let owner = plusCalOwner(scope), layout.controlLocation(label)?.owner == owner else {
                throw Self.incompleteResolution(plusCalPath(scope), "step \(label.ordinal) belongs to a different or missing control owner")
            }
        case .plusCalTransfer(let id):
            guard let algorithm = authoredAlgorithm?.algorithmName,
                  let owner = plusCalOwner(scope),
                  let destination = layout.controlLocation(id),
                  destination.owner == owner || destination.owner == .generated(algorithm: algorithm,
                      purpose: CompilerControlSymbol.done.rawValue) else {
                throw Self.incompleteResolution(plusCalPath(scope), "exit \(id.ordinal) belongs to a different or missing control owner")
            }
        case .plusCalCall(let id, let count):
            guard let procedure = authoredAlgorithm?.procedures.first(where: { $0.id == id }),
                  procedure.parameters.count == count else {
                throw Self.incompleteResolution(plusCalPath(scope), "call \(id.ordinal) has no matching procedure signature")
            }
        }
    }

    private func actionBodyPath(_ id: ActionID) -> String {
        "actions.\(self[id].declaration.name).body"
    }

    private func actionBodyPath(_ scope: IRStructuralScope) -> String {
        if case .action(let id) = scope.owner { return actionBodyPath(id) }
        return "actions"
    }

    private func plusCalPath(_ scope: IRStructuralScope) -> String {
        switch scope.owner {
        case .sequential: "authoredPlusCal.sequentialSteps"
        case .process(let index): "authoredPlusCal.processes[\(index)]"
        case .procedure(let id): "authoredPlusCal.procedures[\(id.ordinal)]"
        default: "authoredPlusCal"
        }
    }

    private func plusCalOwner(_ scope: IRStructuralScope) -> ControlOwner? {
        guard let plan = authoredAlgorithm else { return nil }
        switch scope.owner {
        case .sequential:
            return .sequential(algorithm: plan.algorithmName)
        case .process(let index):
            return .process(algorithm: plan.algorithmName, ordinal: index, typeName: plan.processes[index].swiftType)
        case .procedure(let id):
            return layout.procedure(id).map { .procedure(algorithm: plan.algorithmName, name: $0.name) }
        default:
            return nil
        }
    }
}
