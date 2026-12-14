/// Resolved call identities over the checked compiler program.
/// Function identities distinguish specializations of the same formal body.
package struct ResolvedFunctionID: Hashable, Sendable {
    package let ordinal: Int
    package init(ordinal: Int) { self.ordinal = ordinal }
}
package struct ResolvedFunction: Sendable {
    package let parameters: [(binder: BinderID, type: CompiledValueType)]
    package let resultType: CompiledValueType
    package let body: CompiledExpression
    package let domainGuard: CompiledExpression?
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

package struct CompiledProgram: Sendable {
    package let identity: CompilationIdentity
    let moduleMetadata: CompiledModuleMetadata
    let moduleImports: CompiledModuleImports
    let formalModuleReplacements: [CompiledFormalModuleReplacement]
    let requiredStandardModules: Set<StandardModule>
    package var symmetryNames: [String] { moduleMetadata.symmetrySets.map(\.variableName) }
    package var moduleName: String { moduleMetadata.name }
    package let layout: CompiledLayout
    package var expressionOutlining = ExpressionOutlining()
    /// How the export writes definitions with operator parameters, when every higher-order function fits.
    var operatorParameters: OperatorParameterExport?
    package let behavior: CompiledBehavior
    package let refinements: [CompiledRefinementProgram]
    package let generatedRefinements: [CompiledGeneratedModelRefinement]
    package let enums: CompiledEnums
    /// Implicit conversions required by this program, including their components.
    package let projections: Set<ResolvedProjectionPair>
    package func canProject(source: CompiledValueType, to target: CompiledValueType) -> Bool {
        source == target || projections.contains(.init(source: source, target: target))
    }

    package let variableTypes: [VariableID: CompiledValueType]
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
    package let checkingRegisterTypes: [CheckingRegisterID: CompiledValueType]
    package let bindingTypes: [BinderID: CompiledValueType]
    package let binderNames: [BinderID: String]
    package let functions: [ResolvedFunction]
    /// The author's operator name for each function that is an instance of one of this module's own definitions.
    /// A function without an entry is exported under a generated name. Instances of one definition share a name;
    /// `exportedFunctions` decides whether the export can write them as one definition.
    package var authoredFunctionNames: [ResolvedFunctionID: String] = [:]
    /// The author's name of each function that is an instance of a local (LET) operator of this module.
    /// The export uses it only where the name is free in the whole module.
    package var localFunctionNames: [ResolvedFunctionID: String] = [:]
    /// For each function in `localFunctionNames`, the functions whose definition declares its LET and the number
    /// of its parameters, at the end, that carry captured values. The export uses it to keep a LET in place.
    package var localFunctionScopes: [ResolvedFunctionID: LocalFunctionScope] = [:]
    /// For each function that is the root's typed copy of an imported operator, that operator. The export calls
    /// the operator by name where the copy's text is the operator's own.
    var importedFunctionDefinitions: [ResolvedFunctionID: ImportedDefinition] = [:]
    /// The operator's name for each function that is the root's copy of an imported operator. The export writes
    /// a copy that it does not call by its own name under this name, with a numeric suffix where it is taken.
    var specializedFunctionNames: [ResolvedFunctionID: String] = [:]
    /// The instances of the definitions that the author placed in the PlusCal `define` section.
    var plusCalDefineFunctions: Set<ResolvedFunctionID> = []
    /// The named instances whose `INSTANCE` line the export can write.
    var importedInstances: [ModuleInstanceID: ImportedInstance] = [:]
    let authoredAlgorithm: CompiledAuthoredPlusCalAlgorithmPlan?
    package subscript(_ id: ResolvedFunctionID) -> ResolvedFunction { functions[id.ordinal] }
    package subscript(_ id: ActionID) -> CompiledAction { behavior.actions[id.ordinal] }

    /// Return the selected read only if its checked representation yields the same formal integer.
    package func integerReadComputation(_ rhs: CompiledExpression) -> CompiledExpression? {
        guard rhs.resultType == .int else { return nil }
        let read: CompiledExpression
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

    package func requireImmutableDomain(_ domain: CompiledExpression, path: String) throws {
        var pending = [domain]
        var visited: Set<CompiledExpression> = []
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
}

/// An abstract native program and its state mapping, checked in the concrete program's scope.
package struct CompiledRefinementProgram: Sendable {
    package let id: PropertyID
    package let name: String
    let instance: ModuleInstanceID
    let `operator`: RefinementDecl.Operator
    package let abstract: CompiledProgram
    package let variableMappings: [CompiledStateQuery]
}
