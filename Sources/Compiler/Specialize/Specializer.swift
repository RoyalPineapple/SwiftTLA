import SwiftTLA

private struct PlusCalTranslationNames {
    let declared: Set<String>
    /// The translator renames a variable, parameter or label that it finds twice to `name_` plus a suffix.
    let renamed: [String]

    func allows(_ name: String) -> Bool {
        isPlusCalDeclarationName(name) && !declared.contains(name)
            && !renamed.contains { name.hasPrefix($0 + "_") }
    }
}

private struct CheckedCallSite: Hashable {
    let expression: IRExpr
    let function: ResolvedFunctionID?
}

/// Consumes checking annotations and retains only resolved calls for generation.
func specialize(_ checked: CheckedIR, inputs: CompiledTypeInputs) throws -> IRProgram.Storage {
    // Only this module's own definitions have a name the author wrote in this module.
    let operators = inputs.semantics.operators
    let owned = Array(operators.formalDefinitionIDs.prefix(inputs.moduleMetadata.formalDefinitionCount))
        + Array(operators.recursiveFunctionIDs.prefix(inputs.moduleMetadata.recursiveFunctionCount))
    var authoredNames: [OperatorID: String] = [:]
    for id in owned {
        if let name = inputs.bindings.operatorName(id) { authoredNames[id] = name }
    }
    return try Specializer(checked: checked, inputs: inputs, authoredNames: authoredNames,
        operatorNames: inputs.bindings.operatorNames, importedDefinitions: inputs.importedDefinitions(),
        nextBinder: (inputs.bindings.binders.keys.map(\.ordinal).max() ?? -1) + 1,
        plusCalDefineOperators: inputs.plusCalDefineOperators,
        declaredParameters: operators.definitions.mapValues(\.parameters),
        eagerOperators: Set(operators.definitions.values.filter(\.evaluatesArgumentsEagerly).map(\.id))).resolve()
}

private final class Specializer {
    private typealias Capture = ResolvedFunctionSignature.Capture

    private enum FunctionResolution {
        case resolving(ResolvedFunctionSignature)
        case resolved(ResolvedFunction)

        var signature: ResolvedFunctionSignature {
            switch self {
            case .resolving(let signature): signature
            case .resolved(let function): function.signature
            }
        }
    }

    let checked: CheckedIR
    let inputs: CompiledTypeInputs
    let types: CompiledTypeContext
    let authoredNames: [OperatorID: String]
    /// The name of every operator of the compilation: top-level, local and imported.
    let operatorNames: [OperatorID: String]
    /// The operators of imported modules, with the text a call by name would mean.
    let importedDefinitions: [OperatorID: ImportedDefinition]
    /// The module's own definitions that the author placed in the PlusCal `define` section.
    let plusCalDefineOperators: Set<OperatorID>
    /// The local operators declared in a LET of this module's own text: in a root expression, in one of the
    /// module's own definitions, or in another such local operator.
    var localOperators: Set<OperatorID> = []
    /// For each such local operator, the functions whose own definition text declares it in a LET.
    var letDeclaringFunctions: [OperatorID: Set<ResolvedFunctionID>] = [:]
    /// The operator that each resolved function is an instance of.
    var functionOperators: [OperatorID] = []
    var projectionChecks: [ResolvedProjectionPair: ResolvedReadProjection] = [:]
    var checkedProjectionRoutes = CheckedProjectionRoutes()
    var resolvedExpressions: [CheckedCallSite: IRExpr] = [:]
    private var functions: [FunctionResolution] = []
    var functionIDs: [CheckedOperatorSpecialization: ResolvedFunctionID] = [:]
    var nextBinder: Int
    var binderNames: [BinderID: String]
    /// The parameters that each operator of the compilation declares, value and operator parameters in order.
    let declaredParameters: [OperatorID: [CompiledFormalParameter]]
    let eagerOperators: Set<OperatorID>
    /// For each function, the functions its body calls through an operator parameter, and that parameter.
    var parameterCalls: [ResolvedFunctionID: [ResolvedFunctionID: OperatorID]] = [:]
    /// For each function, the functions its body calls directly.
    var directCalls: [ResolvedFunctionID: Set<ResolvedFunctionID>] = [:]
    /// For each function, each callee with callbacks, and the caller's operator parameter passed for each callback.
    var forwardedCallbacks: [ResolvedFunctionID: [ResolvedFunctionID: [OperatorID: OperatorID]]] = [:]
    /// A function passes two different operators for one callback of the same callee.
    var inconsistentForwarding = false

    init(checked: CheckedIR, inputs: CompiledTypeInputs, authoredNames: [OperatorID: String],
         operatorNames: [OperatorID: String], importedDefinitions: [OperatorID: ImportedDefinition], nextBinder: Int,
         plusCalDefineOperators: Set<OperatorID> = [], declaredParameters: [OperatorID: [CompiledFormalParameter]] = [:],
         eagerOperators: Set<OperatorID> = []) {
        self.eagerOperators = eagerOperators
        self.declaredParameters = declaredParameters
        self.nextBinder = nextBinder
        self.plusCalDefineOperators = plusCalDefineOperators
        self.importedDefinitions = importedDefinitions
        self.authoredNames = authoredNames
        self.operatorNames = operatorNames
        self.checked = checked
        binderNames = inputs.bindings.binders
        self.inputs = inputs
        self.types = inputs.types
    }

    func resolve() throws -> IRProgram.Storage {
        var behavior = try checked.behavior.map(root)
        behavior.outlineGuards()
        let authoredAlgorithm = try checked.authoredAlgorithm.map { try $0.map(root) }
        let replacements = try checked.formalModuleReplacements.map {
            CompiledFormalModuleReplacement(moduleName: $0.moduleName, operatorName: $0.operatorName,
                definitionName: $0.definitionName, expression: try root($0.expression))
        }
        let refinements = try checked.refinements.map { refinement in
            try refinement.mapQueries { _, expression in try root(expression) }
        }
        let generatedRefinements = try checked.generatedRefinements.map { refinement in
            try refinement.map(root)
        }
        let resolvedFunctions: [ResolvedFunction] = try functions.map { resolution in
            guard case .resolved(let function) = resolution else { return try require(nil) }
            return function
        }
        var expressionRoots: [IRExpr] = []
        for action in behavior.actions {
            _ = action.traverse(mode: .read, observe: { _, _ in }) { expression, _, _ in
                expressionRoots.append(expression)
                return expression
            }
        }
        expressionRoots += (behavior.invariants + behavior.reachabilityProperties).map { $0.predicate.expression }
        let outlines = try ExpressionOutlining(roots: expressionRoots,
            parameters: Set(inputs.layout.parameters.map(\.binder)))
        let export = try operatorParameterExport(resolvedFunctions)
        let imported = importedFunctionDefinitions()
        return IRProgram.Storage(identity: inputs.identity, moduleMetadata: inputs.moduleMetadata,
            moduleImports: inputs.moduleImports, formalModuleReplacements: replacements,
            requiredStandardModules: inputs.requiredStandardModules, layout: inputs.layout,
            expressionOutlining: outlines, operatorParameters: export, behavior: behavior, refinements: refinements,
            generatedRefinements: generatedRefinements, enums: types.enums,
            projections: projectionChecks.filter { $0.value != .rejected }, checkedProjectionRoutes: checkedProjectionRoutes,
            variableTypes: checked.variableTypes,
            checkingRegisterTypes: inputs.checkingRegisterTypes, bindingTypes: checked.bindingTypes, binderNames: binderNames,
            functions: resolvedFunctions,
            authoredFunctionNames: authoredFunctionNames(allowingCallbacks: export.map { Set($0.signatures.keys) } ?? []),
            localFunctionNames: localFunctionNames(), localFunctionScopes: localFunctionScopes(),
            importedFunctionDefinitions: imported,
            specializedFunctionNames: specializedFunctionNames(),
            plusCalDefineFunctions: Set(functionIDs.compactMap { key, id -> ResolvedFunctionID? in
                guard case .reference(let operation, _) = key.operation, plusCalDefineOperators.contains(operation),
                      key.captures.isEmpty, key.callbacks.isEmpty else { return nil }
                return id
            }),
            importedInstances: imported.isEmpty ? [:] : inputs.importedInstances(),
            authoredAlgorithm: authoredAlgorithm)
    }

    /// A function can carry its author's name only when the rename cannot change or break the module:
    /// it is an instance of a definition owned by this module, and it takes no capture or callback,
    /// so its parameters are the author's. In a model with a PlusCal algorithm the name must also stay clear
    /// of the names the PlusCal translator declares. Every other function keeps its generated name.
    /// Several instances of one definition share the entry; the export decides whether one definition
    /// can stand for all of them (`IRProgram.exportedFunctions`).
    /// An instance whose only callbacks are its own operator parameters (`allowingCallbacks`) carries the name too:
    /// the export writes it with the author's parameters (`OperatorParameterExport`).
    func authoredFunctionNames(allowingCallbacks higherOrder: Set<ResolvedFunctionID> = []) -> [ResolvedFunctionID: String] {
        let translated = plusCalTranslationNames()
        var names: [ResolvedFunctionID: String] = [:]
        var owners: [String: Set<OperatorID>] = [:]
        for (key, id) in functionIDs {
            guard case .reference(let operation, _) = key.operation,
                  key.captures.isEmpty, key.callbacks.isEmpty || higherOrder.contains(id),
                  let name = authoredNames[operation],
                  // Generated declarations and locals of the export start with an underscore.
                  isTLADeclarationName(name), !name.hasPrefix("_"),
                  translated.map({ $0.allows(name) }) ?? true else { continue }
            names[id] = name
            owners[name, default: []].insert(operation)
        }
        return names.filter { owners[$0.value]?.count == 1 }
    }

    /// The author's name of each function that is an instance of a local operator of this module's own text.
    /// A local name is only unique in its LET, so it is offered only when every operator of the compilation
    /// with that name is such a local operator. The function is a top-level definition in the export and
    /// takes the values it captures as parameters after its own, so the export uses the name only where no
    /// other declaration or bound name has it, and only if every function with the name has the same text
    /// (`IRProgram.exportedFunctions`).
    func localFunctionNames() -> [ResolvedFunctionID: String] {
        let translated = plusCalTranslationNames()
        var operators: [String: Set<OperatorID>] = [:]
        for (id, name) in operatorNames { operators[name, default: []].insert(id) }
        var names: [ResolvedFunctionID: String] = [:]
        for (key, id) in functionIDs {
            guard case .reference(let operation, _) = key.operation,
                  localOperators.contains(operation), key.callbacks.isEmpty,
                  let name = operatorNames[operation],
                  operators[name, default: []].isSubset(of: localOperators),
                  isTLADeclarationName(name), !name.hasPrefix("_"),
                  translated.map({ $0.allows(name) }) ?? true else { continue }
            names[id] = name
        }
        return names
    }

    /// The imported operator that each function is the root's typed copy of. Only a copy without captures or
    /// callbacks has the operator's parameters, so only such a copy can be compared with the operator's text.
    func importedFunctionDefinitions() -> [ResolvedFunctionID: ImportedDefinition] {
        var definitions: [ResolvedFunctionID: ImportedDefinition] = [:]
        for (key, id) in functionIDs {
            guard case .reference(let operation, _) = key.operation, key.captures.isEmpty, key.callbacks.isEmpty,
                  let definition = importedDefinitions[operation] else { continue }
            definitions[id] = definition
        }
        return definitions
    }

    /// The operator's name for each function that is the root's copy of an operator of an imported module.
    /// The export writes a copy it does not call by name under this name, suffixed where the name is taken.
    /// Copies with callbacks are written once with their operator parameters (`OperatorParameterExport`).
    func specializedFunctionNames() -> [ResolvedFunctionID: String] {
        let translated = plusCalTranslationNames()
        var names: [ResolvedFunctionID: String] = [:]
        for (key, id) in functionIDs {
            guard case .reference(let operation, _) = key.operation,
                  authoredNames[operation] == nil, !localOperators.contains(operation),
                  let qualified = operatorNames[operation],
                  let name = qualified.split(separator: "!").last.map(String.init),
                  isTLADeclarationName(name), !name.hasPrefix("_"),
                  translated.map({ $0.allows(name) }) ?? true else { continue }
            names[id] = name
        }
        return names
    }

    /// Where each function with a local name was declared.
    func localFunctionScopes() -> [ResolvedFunctionID: LocalFunctionScope] {
        var scopes: [ResolvedFunctionID: LocalFunctionScope] = [:]
        for id in localFunctionNames().keys {
            scopes[id] = .init(declaringFunctions: letDeclaringFunctions[functionOperators[id.ordinal]] ?? [])
        }
        return scopes
    }

    /// The names that the PlusCal translator declares beside the model's definitions. The compiler does not
    /// allocate them, so a definition that would meet one keeps its generated name.
    private func plusCalTranslationNames() -> PlusCalTranslationNames? {
        guard let algorithm = checked.authoredAlgorithm else { return nil }
        let variables = inputs.layout.variables.map(\.formalName)
        let labels = inputs.layout.controlLocations.map(\.formalName)
        return .init(
            declared: Set(["pc", "stack", "self", "ProcSet", "Init", "Next", "Spec", "vars", "Termination",
                "defaultInitValue", "Done", "Error", algorithm.name]
                + labels + algorithm.processes.map(\.name) + inputs.layout.procedures.map(\.name)),
            renamed: variables + labels)
    }

    func require<Value>(_ value: Value?) throws -> Value {
        guard let value else {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .lowering,
                path: "native.resolution", expected: "complete native annotation", actual: "missing resolved types and bindings",
                nextSafeAction: "Resolve every expression and callback before generating Swift.")
        }
        return value
    }

    /// Whether a LET found while resolving this function (or a root expression) is the module author's text.
    private func declaresAuthoredLocals(_ function: ResolvedFunctionID?) -> Bool {
        guard let function else { return true }
        let operation = functionOperators[function.ordinal]
        return authoredNames[operation] != nil || localOperators.contains(operation)
    }

    func root(_ checked: IRExpr) throws -> IRExpr {
        try expression(checked, function: nil, captures: [:])
    }

    private func expression(
        _ checked: IRExpr, function: ResolvedFunctionID?,
        captures: [Capture.Origin: BinderID]
    ) throws -> IRExpr {
        var pending: [(expression: IRExpr, call: ResolvedFunctionID?, expanded: Bool)] = [
            (checked, nil, false)
        ]
        while let task = pending.popLast() {
            let node = task.expression
            let site = CheckedCallSite(expression: node, function: function)
            if resolvedExpressions[site] != nil { continue }
            if task.expanded {
                if let mapped = try node.mapStructuredOperands({ _, operand in
                    try require(resolvedExpressions[.init(expression: operand, function: function)])
                }) {
                    resolvedExpressions[site] = mapped
                    continue
                }
                let children = try node.children.map {
                    try require(resolvedExpressions[.init(expression: $0, function: function)])
                }
                if case .letIn = node.operation {
                    guard children.count == 1, let body = children.first,
                          body.resultType == node.resultType else {
                        throw CompiledValueType.diagnostic("resolution.scope", "local declarations must preserve their body's result type")
                    }
                    resolvedExpressions[site] = body
                    continue
                }
                if let target = task.call,
                   case .checkedCall(let call, let origin, let operatorParameters) = node.operation {
                    resolvedExpressions[site] = try functions[target.ordinal].signature.call(
                        target, resultType: node.resultType, formals: children
                    ) { capture in
                        try captureArgument(capture, call: call, origin: origin,
                            operatorParameters: operatorParameters, captures: captures)
                    }
                    continue
                }
                var operation = node.operation
                if case .boundValue(let binder) = operation,
                   let parameter = captures[.init(callbacks: [], binder: binder)] {
                    operation = .boundValue(parameter)
                }
                if case .boundValue(let binder) = operation {
                    guard binderNames[binder] != nil else {
                        throw CompiledValueType.diagnostic("resolution.binding[\(binder.ordinal)]", "no declaration for the resolved binder")
                    }
                    // A read can have a wider type than its declaration, and its emission then converts it.
                    if let stored = self.checked.bindingTypes[binder] {
                        _ = types.canProjectRead(stored, to: node.resultType, checks: &projectionChecks)
                    }
                }
                if case .assertView = operation, let source = children.first {
                    checkedProjectionRoutes.resolve(source.resultType, to: node.resultType, in: types,
                        checks: &projectionChecks)
                }
                if case .convert = operation, let source = children.first {
                    try node.validateResolvedConversion(from: source, in: types, checks: &projectionChecks)
                }
                resolvedExpressions[site] = .init(operation: operation, resultType: node.resultType, children: children)
                continue
            }
            try node.validateOperandArity()
            if case .letIn(let operators) = node.operation, declaresAuthoredLocals(function) {
                localOperators.formUnion(operators)
                if let function {
                    for operation in operators { letDeclaringFunctions[operation, default: []].insert(function) }
                }
            }
            for type in [node.resultType, node.computationType] where !type.resolved {
                throw CompiledValueType.unresolvedDiagnostic(type, at: "expression.\(node.operation.diagnosticName)")
            }
            let call: ResolvedFunctionID?
            if case .checkedCall(let annotation, let origin, let operatorParameters) = node.operation {
                if let origin, operatorParameters.contains(origin), !annotation.callbackArguments.isEmpty {
                    throw CompiledValueType.diagnostic("callback", "operator-valued callback parameters are unsupported")
                }
                let target = try self.function(annotation)
                if let function {
                    recordCall(to: target, in: function, call: annotation, origin: origin,
                        operatorParameters: operatorParameters)
                }
                call = target
            } else { call = nil }
            pending.append((node, call, true))
            node.forEachStructuralOperand(reversed: true) { _, child in pending.append((child, nil, false)) }
        }
        return try require(resolvedExpressions[.init(expression: checked, function: function)])
    }

    private func captureArgument(
        _ capture: Capture, call: CheckedOperatorCall, origin: OperatorID?,
        operatorParameters: Set<OperatorID>, captures: [Capture.Origin: BinderID]
    ) throws -> IRExpr {
        var key = capture.origin
        if let origin, operatorParameters.contains(origin) {
            key.callbacks.insert(origin, at: 0)
        } else if let parameter = key.callbacks.first, let actual = call.callbackArguments[parameter] {
            key.callbacks.removeFirst()
            if case .reference(let origin, _) = actual, operatorParameters.contains(origin) {
                key.callbacks.insert(origin, at: 0)
            }
        }
        let binder = try captures[key] ?? require(key.callbacks.isEmpty ? key.binder : nil)
        return .init(operation: .boundValue(binder), resultType: capture.parameter.type, children: [])
    }

    private func captureParameters(_ call: CheckedOperatorCall) throws -> [Capture] {
        var captures = call.specialization.captures.sorted { $0.key.ordinal < $1.key.ordinal }.map {
            (Capture.Origin(callbacks: [], binder: $0.key), $0.value)
        }
        var pending = call.specialization.callbacks.sorted { $0.key.ordinal > $1.key.ordinal }.map {
            ([$0.key], $0.value)
        }
        while let (path, callback) = pending.popLast() {
            captures += callback.captures.sorted { $0.key.ordinal < $1.key.ordinal }.map {
                (Capture.Origin(callbacks: path, binder: $0.key), $0.value)
            }
            pending += callback.callbacks.sorted { $0.key.ordinal > $1.key.ordinal }.map {
                (path + [$0.key], $0.value)
            }
        }
        return try captures.map { key, type in
            defer { nextBinder += 1 }
            let binder = BinderID(ordinal: nextBinder)
            binderNames[binder] = try require(binderNames[key.binder])
            return .init(origin: key, parameter: (binder, type))
        }
    }

    func function(_ call: CheckedOperatorCall) throws -> ResolvedFunctionID {
        let key = call.specialization
        if let id = functionIDs[key] { return id }
        let id = ResolvedFunctionID(ordinal: functions.count)
        functionIDs[key] = id
        functionOperators.append(key.operation.declarationID)
        let signature = ResolvedFunctionSignature(formals: call.parameters, captures: try captureParameters(call),
            evaluatesFormalsEagerly: eagerOperators.contains(key.operation.declarationID))
        functions.append(.resolving(signature))
        let captures = Dictionary(uniqueKeysWithValues: signature.captures.map { ($0.origin, $0.parameter.binder) })
        guard case .checked(let checkedBody, let checkedGuard) = call.implementation else {
            return try require(nil)
        }
        let body = try expression(checkedBody, function: id, captures: captures)
        let domainGuard = try checkedGuard.map { try expression($0, function: id, captures: captures) }
        functions[id.ordinal] = .resolved(.init(signature: signature, resultType: call.result, body: body, domainGuard: domainGuard))
        return id
    }
}

// MARK: - Operator parameters as written

extension Specializer {
    /// Records how a function's body calls `target`: through one of its operator parameters, or directly, and
    /// which of its operator parameters it passes on as callbacks.
    fileprivate func recordCall(
        to target: ResolvedFunctionID, in function: ResolvedFunctionID, call: CheckedOperatorCall,
        origin: OperatorID?, operatorParameters: Set<OperatorID>
    ) {
        if let origin, operatorParameters.contains(origin) {
            parameterCalls[function, default: [:]][target] = origin
        } else {
            directCalls[function, default: []].insert(target)
        }
        for (parameter, actual) in call.callbackArguments {
            guard case .reference(let passed, _) = actual, operatorParameters.contains(passed) else { continue }
            if let previous = forwardedCallbacks[function]?[target]?[parameter], previous != passed {
                inconsistentForwarding = true
            }
            forwardedCallbacks[function, default: [:]][target, default: [:]][parameter] = passed
        }
    }

    /// The plan for writing higher-order definitions as the author did, or nil when the program has none or one of
    /// them does not fit (`OperatorParameterExport`).
    func operatorParameterExport(_ functions: [ResolvedFunction]) throws -> OperatorParameterExport? {
        guard !inconsistentForwarding else { return nil }
        let higherOrder = functionIDs.filter { !$0.key.callbacks.isEmpty }
        let higherOrderIDs = Set(higherOrder.values)
        let lambdas = Set(functionIDs.compactMap { key, id -> ResolvedFunctionID? in
            if case .lambda = key.operation { return id }
            return nil
        })
        guard !higherOrder.isEmpty || !lambdas.isEmpty else { return nil }
        var export = OperatorParameterExport()
        export.lambdas = lambdas
        export.parameterCalls = parameterCalls
        export.forwarded = forwardedCallbacks
        for key in functionIDs.keys {
            for case .operator(let parameter, _) in declaredParameters[key.operation.declarationID] ?? [] {
                guard let name = operatorNames[parameter]?.split(separator: "!").last.map(String.init) else { return nil }
                export.parameterNames[parameter] = name
            }
        }
        // A call through an operator parameter is written `op(...)`; the same callee called directly is not.
        for (function, calls) in parameterCalls where !(directCalls[function] ?? []).isDisjoint(with: calls.keys) {
            return nil
        }
        // Instances of the same callback, found by its identity.
        var instances: [CheckedCallbackIdentity: [ResolvedFunctionID]] = [:]
        for (key, id) in functionIDs {
            instances[.init(operation: key.operation, captures: key.captures, callbacks: key.callbacks), default: []]
                .append(id)
        }
        var callers: [ResolvedFunctionID: Set<ResolvedFunctionID?>] = [:]
        for (site, resolved) in resolvedExpressions {
            if case .call(let callee) = resolved.operation { callers[callee, default: []].insert(site.function) }
        }
        for (key, id) in higherOrder {
            let declared = declaredParameters[key.operation.declarationID] ?? []
            let own = Set(declared.compactMap { parameter -> OperatorID? in
                if case .operator(let operation, _) = parameter { return operation }
                return nil
            })
            if lambdas.contains(id) { continue }
            if own.isEmpty {
                // A local operator that calls an operator parameter of the definition around it: only a local operator has
                // callbacks without operator parameters of its own.
                guard case .reference(let operation, _) = key.operation,
                      let name = operatorNames[operation]?.split(separator: "!").last.map(String.init),
                      isTLADeclarationName(name), !name.hasPrefix("_")
                else { return nil }
                export.localNames[id] = name
                continue
            }
            guard key.captures.isEmpty, Set(key.callbacks.keys).isSubset(of: own) else { return nil }
            export.signatures[id] = declared.map { parameter in
                switch parameter {
                case .value: .value
                case .operator(let operation, let arity): .operator(operation, arity: arity)
                }
            }
            for parameter in own {
                let forwardedEverywhere = (callers[id] ?? []).allSatisfy { caller in
                    caller.flatMap { forwardedCallbacks[$0]?[id]?[parameter] } != nil
                }
                if forwardedEverywhere { continue }
                // A concrete callback is written from the one instance of its operator.
                guard let identity = key.callbacks[parameter], let candidates = instances[identity],
                      candidates.count == 1, let argument = candidates.first,
                      lambdas.contains(argument) || !higherOrderIDs.contains(argument)
                else { return nil }
                export.arguments[id, default: [:]][parameter] = argument
            }
        }
        // An enclosed function is called by one function with a signature, its owner, and by itself. Every call from
        // the owner passes the same owner's parameters for the values it captures; its calls to itself pass them on.
        for id in export.localNames.keys {
            let calling = (callers[id] ?? []).subtracting([id])
            guard calling.count == 1, let caller = calling.first, let owner = caller,
                  export.signatures[owner] != nil else { return nil }
            let signature = functions[id.ordinal].signature
            let ownerParameters = Set(functions[owner.ordinal].parameters.map(\.binder))
            var passed: Set<[BinderID]> = []
            for (site, resolved) in resolvedExpressions {
                guard case .call(let callee) = resolved.operation, callee == id else { continue }
                let captures = try signature.arguments(resolved.children, for: id).lexicalCaptures
                let binders = captures.compactMap { argument -> BinderID? in
                    guard argument.children.isEmpty, case .boundValue(let binder) = argument.operation else { return nil }
                    return binder
                }
                guard binders.count == captures.count else { return nil }
                if site.function == id {
                    guard binders == signature.lexicalCaptures.map(\.parameter.binder) else { return nil }
                } else {
                    guard binders.allSatisfy(ownerParameters.contains) else { return nil }
                    passed.insert(binders)
                }
            }
            guard passed.count == 1, let binders = passed.first else { return nil }
            export.owners[id] = owner
            export.capturedBinders[id] = binders
        }
        // TLA+ has no RECURSIVE operator with an operator parameter.
        let recursive = try CallCycles(functions: functions).recursive
        guard !export.signatures.keys.contains(where: { recursive.contains($0.ordinal) }) else { return nil }
        return export
    }
}
