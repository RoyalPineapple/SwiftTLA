extension CompiledProgram {
    package init(inputs: CompiledTypeInputs) throws {
        var checker = try CompiledTypeChecker(inputs: inputs)
        let checked = try checker.checkProgram()
        self = try ProgramResolver(checked: checked, types: inputs.types,
            nextBinder: (inputs.bindings.binders.keys.map(\.ordinal).max() ?? -1) + 1).resolve()
        let checkedInitializations = Dictionary(uniqueKeysWithValues: checked.behavior.initializations.map {
            ($0.variable, $0.initialization)
        })
        let resolvedInitializations = Dictionary(uniqueKeysWithValues: behavior.initializations.map {
            ($0.variable, $0.initialization)
        })
        for original in inputs.semantics.behavior.initializations {
            let name = inputs.layout.variables[original.variable.ordinal].declaration.name
            let path = "variables.\(name).initialization"
            if variableTypes[original.variable] == .int {
                try StraightLineAssignmentCheck.verifyResolvedInitialIntExpression(
                    original.initialization, checked: checkedInitializations[original.variable],
                    resolved: resolvedInitializations[original.variable], at: path)
            }
            try StraightLineAssignmentCheck.verifyResolvedInitialControlLocation(
                original.initialization, resolved: resolvedInitializations[original.variable], at: path)
        }
        for action in inputs.semantics.behavior.actions {
            let control = requiresOrderedIntOutput(action.id) ? layout.programCounterID() : nil
            let resolved = behavior.actions.first { $0.id == action.id }
            var definitions = try StraightLineAssignmentCheck.verifyResolved(action,
                resolved: resolved, variableTypes: inputs.variableTypes,
                resolvedVariableTypes: variableTypes, resolvedBindingTypes: bindingTypes,
                orderedControl: control)
            var uncheckedReason = "the action is outside the resolved scalar assignment rule"
            if definitions == nil, action.bindings.isEmpty, let resolved,
               enums.projectedAssignmentBinders(in: resolved.body) != nil {
                // shortcut: a projected-rule mismatch leaves the action unchecked instead of rejecting it,
                // because this rule does not model every projection the resolver inserts; it is recorded below.
                do {
                    definitions = try StraightLineAssignmentCheck.verifyResolved(action, resolved: resolved,
                        variableTypes: inputs.variableTypes, resolvedVariableTypes: variableTypes,
                        resolvedBindingTypes: bindingTypes, projectedProgram: self)
                } catch {
                    let detail = (error as? CompilationDiagnostic)?.actual ?? String(describing: error)
                    uncheckedReason = "the projected assignment rule did not match: \(detail)"
                }
            }
            if let definitions {
                verifiedDefinitions[action.id] = definitions
                resolvedAssignmentValidation.record(action.id, .validated)
            } else {
                resolvedAssignmentValidation.record(action.id, .unchecked(reason: uncheckedReason))
            }
        }
    }
}

/// A capture path distinguishes a callback's closed-over value from a same-named
/// parameter in the function forwarding that callback.
private struct CaptureKey: Hashable {
    var callbacks: [OperatorID]
    let binder: BinderID
}

private struct CaptureParameter {
    let key: CaptureKey
    let binder: BinderID
    let type: CompiledValueType
}

private struct CheckedCallSite: Hashable {
    let expression: CompiledExpression
    let function: ResolvedFunctionID?
}

/// Consumes checking annotations and retains only resolved calls for generation.
private final class ProgramResolver {
    let checked: CompiledProgram
    let types: CompiledTypeContext
    var projectionChecks: [ResolvedProjectionPair: Bool] = [:]
    var resolvedExpressions: [CheckedCallSite: CompiledExpression] = [:]
    var functions: [ResolvedFunction?] = []
    var functionIDs: [CheckedOperatorSpecialization: ResolvedFunctionID] = [:]
    var functionCaptures: [[CaptureParameter]] = []
    var nextBinder: Int
    var binderNames: [BinderID: String]

    init(checked: CompiledProgram, types: CompiledTypeContext, nextBinder: Int) {
        self.nextBinder = nextBinder
        self.checked = checked
        binderNames = checked.binderNames
        self.types = types
    }

    func resolve() throws -> CompiledProgram {
        var behavior = try checked.behavior.map(root)
        behavior.outlineGuards()
        let authoredAlgorithm = try checked.authoredAlgorithm.map { try $0.map(root) }
        let replacements = try checked.formalModuleReplacements.map {
            CompiledFormalModuleReplacement(moduleName: $0.moduleName, operatorName: $0.operatorName,
                definitionName: $0.definitionName, expression: try root($0.expression))
        }
        let refinements = try checked.refinements.map { refinement in
            CompiledRefinementProgram(id: refinement.id, name: refinement.name, instance: refinement.instance,
                operator: refinement.operator, abstract: refinement.abstract,
                variableMappings: try refinement.variableMappings.map { try $0.map(root) })
        }
        let generatedRefinements = try checked.generatedRefinements.map { refinement in
            try refinement.map(root)
        }
        let projections = Set(projectionChecks.compactMap { pair, allowed in allowed ? pair : nil })
        let resolvedFunctions = try functions.map { try require($0) }
        for (index, function) in resolvedFunctions.enumerated() {
            for (offset, parameter) in function.parameters.enumerated() where !parameter.type.resolved {
                throw CompiledValueType.unresolvedDiagnostic(parameter.type, at: "function[\(index)].parameter[\(offset)]")
            }
            guard function.resultType.resolved else {
                throw CompiledValueType.unresolvedDiagnostic(function.resultType, at: "function[\(index)].result")
            }
        }
        var expressionRoots: [CompiledExpression] = []
        for action in behavior.actions {
            _ = action.map { expressionRoots.append($0); return $0 }
        }
        expressionRoots += (behavior.invariants + behavior.reachabilityProperties).map { $0.predicate.expression }
        let outlines = ExpressionOutlining(roots: expressionRoots,
            parameters: Set(checked.layout.parameters.map(\.binder)))
        let program = CompiledProgram(identity: checked.identity, moduleMetadata: checked.moduleMetadata,
            moduleImports: checked.moduleImports, formalModuleReplacements: replacements,
            requiredStandardModules: checked.requiredStandardModules, layout: checked.layout,
            expressionOutlining: outlines, behavior: behavior, refinements: refinements,
            generatedRefinements: generatedRefinements, enums: checked.enums,
            projections: projections, variableTypes: checked.variableTypes,
            checkingRegisterTypes: checked.checkingRegisterTypes, bindingTypes: checked.bindingTypes, binderNames: binderNames,
            functions: resolvedFunctions, authoredAlgorithm: authoredAlgorithm)
        try program.validateInitializationDependencies()
        for register in checked.layout.checkingRegisters {
            try program.requireImmutableDomain(try require(behavior.checkingRegisterInitializations[register.id]),
                path: "checkingRegisters.\(register.reference.name).initial at \(register.reference.sourceSpan)")
        }
        for parameter in checked.layout.parameters {
            try program.requireImmutableDomain(try require(behavior.parameterDomains[parameter.binder]),
                path: "parameters.\(parameter.reference.name).domain at \(parameter.reference.sourceSpan)")
        }
        for property in behavior.temporalProperties {
            for binding in property.bindings {
                try program.requireImmutableDomain(binding.domain,
                    path: "temporalProperties.\(property.name).bindings.\(binding.sourceName)")
            }
        }
        for action in behavior.actions {
            for binding in action.bindings {
                try program.requireImmutableDomain(binding.domain,
                    path: "actions.\(checked.layout.actions[action.id.ordinal].declaration.name).bindings.\(binding.sourceName).domain")
            }
        }
        for refinement in generatedRefinements {
            for parameter in refinement.parameters {
                try program.requireImmutableDomain(parameter.value.expression,
                    path: "generatedModelInstances.\(refinement.instanceName).bindings.\(parameter.fieldName)")
            }
        }
        return program
    }

    func require<Value>(_ value: Value?) throws -> Value {
        guard let value else {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .lowering,
                path: "native.resolution", expected: "complete native annotation", actual: "missing resolved types and bindings",
                nextSafeAction: "Resolve every expression and callback before generating Swift.")
        }
        return value
    }

    func root(_ checked: CompiledExpression) throws -> CompiledExpression {
        try expression(checked, function: nil, captures: [:])
    }

    func expression(
        _ checked: CompiledExpression, function: ResolvedFunctionID?,
        captures: [CaptureKey: BinderID]
    ) throws -> CompiledExpression {
        var pending: [(expression: CompiledExpression, call: ResolvedFunctionID?, expanded: Bool)] = [
            (checked, nil, false)
        ]
        while let task = pending.popLast() {
            let node = task.expression
            let site = CheckedCallSite(expression: node, function: function)
            if resolvedExpressions[site] != nil { continue }
            if task.expanded {
                var children = try node.children.map {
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
                var operation = task.call.map(CompiledOperation.call) ?? node.operation
                if let target = task.call,
                   case .checkedCall(let call, let origin, let operatorParameters) = node.operation {
                    children += try captureArguments(for: target, call: call, origin: origin,
                        operatorParameters: operatorParameters, captures: captures)
                }
                if case .boundValue(let binder) = operation,
                   let parameter = captures[.init(callbacks: [], binder: binder)] {
                    operation = .boundValue(parameter)
                }
                if case .assertView = operation, let source = children.first {
                    _ = types.canProjectRead(source.resultType, to: node.resultType, checks: &projectionChecks)
                }
                if case .convert = operation, let source = children.first {
                    guard types.canProjectRead(source.resultType, to: node.resultType, checks: &projectionChecks) else {
                        throw CompiledValueType.diagnostic("conversion", "the checked expression requires an unsupported conversion")
                    }
                }
                resolvedExpressions[site] = .init(operation: operation, resultType: node.resultType, children: children)
                continue
            }
            for type in [node.resultType, node.computationType] where !type.resolved {
                throw CompiledValueType.unresolvedDiagnostic(type, at: "expression.\(node.operation.diagnosticName)")
            }
            let call: ResolvedFunctionID?
            if case .checkedCall(let annotation, let origin, let operatorParameters) = node.operation {
                guard node.children.count == annotation.parameters.count else { return try require(nil) }
                if let origin, operatorParameters.contains(origin), !annotation.callbackArguments.isEmpty {
                    throw CompiledValueType.diagnostic("callback", "operator-valued callback parameters are unsupported")
                }
                call = try self.function(annotation)
            } else { call = nil }
            pending.append((node, call, true))
            pending.append(contentsOf: node.children.reversed().map { ($0, nil, false) })
        }
        return try require(resolvedExpressions[.init(expression: checked, function: function)])
    }

    private func captureArguments(
        for target: ResolvedFunctionID, call: CheckedOperatorCall, origin: OperatorID?,
        operatorParameters: Set<OperatorID>, captures: [CaptureKey: BinderID]
    ) throws -> [CompiledExpression] {
        try functionCaptures[target.ordinal].map { capture in
            var key = capture.key
            if let origin, operatorParameters.contains(origin) {
                key.callbacks.insert(origin, at: 0)
            } else if let parameter = key.callbacks.first, let actual = call.callbackArguments[parameter] {
                key.callbacks.removeFirst()
                if case .reference(let origin, _) = actual, operatorParameters.contains(origin) {
                    key.callbacks.insert(origin, at: 0)
                }
            }
            let binder = try captures[key] ?? require(key.callbacks.isEmpty ? key.binder : nil)
            return .init(operation: .boundValue(binder), resultType: capture.type, children: [])
        }
    }

    private func captureParameters(_ call: CheckedOperatorCall) throws -> [CaptureParameter] {
        var captures = call.specialization.captures.sorted { $0.key.ordinal < $1.key.ordinal }.map {
            (CaptureKey(callbacks: [], binder: $0.key), $0.value)
        }
        var pending = call.specialization.callbacks.sorted { $0.key.ordinal > $1.key.ordinal }.map {
            ([$0.key], $0.value)
        }
        while let (path, callback) = pending.popLast() {
            captures += callback.captures.sorted { $0.key.ordinal < $1.key.ordinal }.map {
                (CaptureKey(callbacks: path, binder: $0.key), $0.value)
            }
            pending += callback.callbacks.sorted { $0.key.ordinal > $1.key.ordinal }.map {
                (path + [$0.key], $0.value)
            }
        }
        return try captures.map { key, type in
            defer { nextBinder += 1 }
            let binder = BinderID(ordinal: nextBinder)
            binderNames[binder] = try require(binderNames[key.binder])
            return .init(key: key, binder: binder, type: type)
        }
    }

    func function(_ call: CheckedOperatorCall) throws -> ResolvedFunctionID {
        let key = call.specialization
        if let id = functionIDs[key] { return id }
        let id = ResolvedFunctionID(ordinal: functions.count)
        functionIDs[key] = id
        functions.append(nil)
        let parameters = try captureParameters(call)
        functionCaptures.append(parameters)
        let captures = Dictionary(uniqueKeysWithValues: parameters.map { ($0.key, $0.binder) })
        guard case .checked(let checkedBody, let checkedGuard) = call.implementation else {
            return try require(nil)
        }
        let body = try expression(checkedBody, function: id, captures: captures)
        let domainGuard = try checkedGuard.map { try expression($0, function: id, captures: captures) }
        functions[id.ordinal] = .init(parameters: call.parameters + parameters.map { ($0.binder, $0.type) },
            resultType: call.result, body: body, domainGuard: domainGuard)
        return id
    }
}
