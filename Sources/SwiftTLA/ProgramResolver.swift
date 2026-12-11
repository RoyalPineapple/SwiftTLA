extension CompiledProgram {
    package init(inputs: CompiledTypeInputs) throws {
        var checker = try CompiledTypeChecker(inputs: inputs)
        let checked = try checker.checkProgram()
        // Only this module's own definitions have a name the author wrote in this module.
        let operators = inputs.semantics.operators
        let owned = Array(operators.formalDefinitionIDs.prefix(inputs.moduleMetadata.formalDefinitionCount))
            + Array(operators.recursiveFunctionIDs.prefix(inputs.moduleMetadata.recursiveFunctionCount))
        var authoredNames: [OperatorID: String] = [:]
        for id in owned {
            if let name = inputs.bindings.operatorName(id) { authoredNames[id] = name }
        }
        var program = try ProgramResolver(checked: checked, types: inputs.types, authoredNames: authoredNames,
            operatorNames: inputs.bindings.operatorNames, importedDefinitions: inputs.importedDefinitions(),
            nextBinder: (inputs.bindings.binders.keys.map(\.ordinal).max() ?? -1) + 1,
            plusCalDefineOperators: inputs.plusCalDefineOperators).resolve()
        if !program.importedFunctionDefinitions.isEmpty { program.importedInstances = inputs.importedInstances() }
        self = program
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
    let expression: CompiledExpression
    let function: ResolvedFunctionID?
}

/// Consumes checking annotations and retains only resolved calls for generation.
private final class ProgramResolver {
    let checked: CompiledProgram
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
    var projectionChecks: [ResolvedProjectionPair: Bool] = [:]
    var resolvedExpressions: [CheckedCallSite: CompiledExpression] = [:]
    var functions: [ResolvedFunction?] = []
    var functionIDs: [CheckedOperatorSpecialization: ResolvedFunctionID] = [:]
    var functionCaptures: [[CaptureParameter]] = []
    var nextBinder: Int
    var binderNames: [BinderID: String]

    init(checked: CompiledProgram, types: CompiledTypeContext, authoredNames: [OperatorID: String],
         operatorNames: [OperatorID: String], importedDefinitions: [OperatorID: ImportedDefinition], nextBinder: Int,
         plusCalDefineOperators: Set<OperatorID> = []) {
        self.nextBinder = nextBinder
        self.plusCalDefineOperators = plusCalDefineOperators
        self.importedDefinitions = importedDefinitions
        self.authoredNames = authoredNames
        self.operatorNames = operatorNames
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
            functions: resolvedFunctions, authoredFunctionNames: authoredFunctionNames(),
            localFunctionNames: localFunctionNames(), localFunctionScopes: localFunctionScopes(),
            importedFunctionDefinitions: importedFunctionDefinitions(),
            specializedFunctionNames: specializedFunctionNames(),
            plusCalDefineFunctions: Set(functionIDs.compactMap { key, id -> ResolvedFunctionID? in
                guard case .reference(let operation, _) = key.operation, plusCalDefineOperators.contains(operation),
                      key.captures.isEmpty, key.callbacks.isEmpty else { return nil }
                return id
            }),
            authoredAlgorithm: authoredAlgorithm)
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

    /// A function can carry its author's name only when the rename cannot change or break the module:
    /// it is an instance of a definition owned by this module, and it takes no capture or callback,
    /// so its parameters are the author's. In a model with a PlusCal algorithm the name must also stay clear
    /// of the names the PlusCal translator declares. Every other function keeps its generated name.
    /// Several instances of one definition share the entry; the export decides whether one definition
    /// can stand for all of them (`CompiledProgram.exportedFunctions`).
    func authoredFunctionNames() -> [ResolvedFunctionID: String] {
        let translated = plusCalTranslationNames()
        var names: [ResolvedFunctionID: String] = [:]
        var owners: [String: Set<OperatorID>] = [:]
        for (key, id) in functionIDs {
            guard case .reference(let operation, _) = key.operation,
                  key.captures.isEmpty, key.callbacks.isEmpty,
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
    /// (`CompiledProgram.exportedFunctions`).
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

    /// The operator's name for each function that is a specialised copy of a named operator: an instance that
    /// takes a callback (its operator parameter is fixed, so its parameters are fewer than the author's), or a
    /// copy of an operator of an imported module. A LAMBDA passed as a callback takes the name of the operator
    /// parameter it is passed as (the first in name order when it is passed as several); a LAMBDA applied in
    /// place has no name, so its function keeps a generated one.
    func specializedFunctionNames() -> [ResolvedFunctionID: String] {
        let translated = plusCalTranslationNames()
        var parameterNames: [OperatorID: Set<String>] = [:]
        for key in functionIDs.keys {
            for (parameter, callback) in key.callbacks {
                guard case .lambda(let lambda, _) = callback.operation, let name = operatorNames[parameter] else { continue }
                parameterNames[lambda, default: []].insert(name)
            }
        }
        var names: [ResolvedFunctionID: String] = [:]
        for (key, id) in functionIDs {
            let qualified: String
            switch key.operation {
            case .reference(let operation, _):
                guard !key.callbacks.isEmpty || (authoredNames[operation] == nil && !localOperators.contains(operation)),
                      let name = operatorNames[operation] else { continue }
                qualified = name
            case .lambda(let lambda, _):
                guard let name = parameterNames[lambda]?.min() else { continue }
                qualified = name
            }
            guard let name = qualified.split(separator: "!").last.map(String.init),
                  isTLADeclarationName(name), !name.hasPrefix("_"),
                  translated.map({ $0.allows(name) }) ?? true else { continue }
            names[id] = name
        }
        return names
    }

    /// Where each function with a local name was declared, and how many of its parameters are captured values.
    func localFunctionScopes() -> [ResolvedFunctionID: LocalFunctionScope] {
        var scopes: [ResolvedFunctionID: LocalFunctionScope] = [:]
        for id in localFunctionNames().keys {
            scopes[id] = .init(declaringFunctions: letDeclaringFunctions[functionOperators[id.ordinal]] ?? [],
                capturedParameterCount: functionCaptures[id.ordinal].count)
        }
        return scopes
    }

    /// The names that the PlusCal translator declares beside the model's definitions. The compiler does not
    /// allocate them, so a definition that would meet one keeps its generated name.
    private func plusCalTranslationNames() -> PlusCalTranslationNames? {
        guard let algorithm = checked.authoredAlgorithm else { return nil }
        let variables = checked.layout.variables.map(\.formalName)
        let labels = checked.layout.controlLocations.map(\.formalName)
        return .init(
            declared: Set(["pc", "stack", "self", "ProcSet", "Init", "Next", "Spec", "vars", "Termination",
                "defaultInitValue", "Done", "Error", algorithm.name]
                + labels + algorithm.processes.map(\.name) + checked.layout.procedures.map(\.name)),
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
        functionOperators.append(key.operation.declarationID)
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
