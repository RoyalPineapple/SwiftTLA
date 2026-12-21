import SwiftTLA

private struct CheckedCallSite: Hashable {
    let expression: IRExpr
    let function: ResolvedFunctionID?
}

/// Consumes checking annotations and retains only resolved calls for generation.
func specialize(_ checked: CheckedIR, inputs: CompiledTypeInputs) throws -> IRProgram.Storage {
    let operators = inputs.semantics.operators
    return try Specializer(checked: checked, inputs: inputs,
        nextBinder: (inputs.bindings.binders.keys.map(\.ordinal).max() ?? -1) + 1,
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
    var projectionChecks: [ResolvedProjectionPair: ResolvedReadProjection] = [:]
    var checkedProjectionRoutes = CheckedProjectionRoutes()
    var resolvedExpressions: [CheckedCallSite: IRExpr] = [:]
    private var functions: [FunctionResolution] = []
    var functionIDs: [CheckedOperatorSpecialization: ResolvedFunctionID] = [:]
    var nextBinder: Int
    var binderNames: [BinderID: String]
    let eagerOperators: Set<OperatorID>

    init(checked: CheckedIR, inputs: CompiledTypeInputs, nextBinder: Int, eagerOperators: Set<OperatorID>) {
        self.eagerOperators = eagerOperators
        self.nextBinder = nextBinder
        self.checked = checked
        binderNames = inputs.bindings.binders
        self.inputs = inputs
        self.types = inputs.types
    }

    func resolve() throws -> IRProgram.Storage {
        var behavior = try checked.behavior.map(root)
        behavior.outlineGuards()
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
        expressionRoots += (behavior.invariants + behavior.reachabilityProperties).compactMap { $0.loweredQuery?.expression }
        let outlines = try ExpressionOutlining(roots: expressionRoots,
            parameters: Set(inputs.layout.parameters.map(\.binder)))
        return IRProgram.Storage(identity: inputs.identity, moduleMetadata: inputs.moduleMetadata,
            moduleImports: inputs.moduleImports, formalModuleReplacements: replacements,
            requiredStandardModules: inputs.requiredStandardModules, layout: inputs.layout,
            expressionOutlining: outlines, behavior: behavior, refinements: refinements,
            generatedRefinements: generatedRefinements, enums: types.enums,
            projections: projectionChecks.filter { $0.value != .rejected }, checkedProjectionRoutes: checkedProjectionRoutes,
            variableTypes: checked.variableTypes,
            checkingRegisterTypes: inputs.checkingRegisterTypes, bindingTypes: checked.bindingTypes, binderNames: binderNames,
            functions: resolvedFunctions)
    }

    func require<Value>(_ value: Value?) throws -> Value {
        guard let value else {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .lowering,
                path: "native.resolution", expected: "complete native annotation", actual: "missing resolved types and bindings",
                nextSafeAction: "Resolve every expression and callback before generating Swift.")
        }
        return value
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
            for type in [node.resultType, node.computationType] where !type.resolved {
                throw CompiledValueType.unresolvedDiagnostic(type, at: "expression.\(node.operation.diagnosticName)")
            }
            let call: ResolvedFunctionID?
            if case .checkedCall(let annotation, let origin, let operatorParameters) = node.operation {
                if let origin, operatorParameters.contains(origin), !annotation.callbackArguments.isEmpty {
                    throw CompiledValueType.diagnostic("callback", "operator-valued callback parameters are unsupported")
                }
                call = try self.function(annotation)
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
