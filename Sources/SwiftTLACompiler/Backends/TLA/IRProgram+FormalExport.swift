import SwiftTLA
import SwiftTLACompilerSupport

package struct CompiledRefinementLink: Sendable {
    package let program: IRProgram
    package let includesControl: Bool
    package let sourceTargetPaths: [String: String]

    package init(program: IRProgram, includesControl: Bool, sourceTargetPaths: [String: String]) {
        self.program = program
        self.includesControl = includesControl
        self.sourceTargetPaths = sourceTargetPaths
    }
}

extension IRProgram {
    package func render(assumptions scenario: any AssumptionValidationScenario) throws -> RenderedSpecification {
        var result = try render(validation: nil, configuration: scenario.formalParameters())
        guard result.isAssumptionsOnly else { throw CompiledValueType.diagnostic("assumptions", "expected a stateless assumption module") }
        result.compiledValidation = (scenario.name, identity)
        return result
    }

    /// Specializes the resolved formal output for one authored validation.
    package func render<Scenario: ModelValidationScenario>(
        external scenario: Scenario,
        parameters: TLAStateProjection,
        refinementTargets: [String: CompiledRefinementLink],
        sourceTargetPaths: [String: String]
    ) throws -> RenderedSpecification {
        if scenario.checking.globalFreeze != nil, case .simulation = scenario.checkingMode {
            throw CompiledValueType.diagnostic("validation", "global freeze requires breadth-first exploration")
        }
        let base = try render(validation: nil, configuration: parameters, refinementTargets: refinementTargets,
            sourceTargetPaths: sourceTargetPaths, globalFreeze: scenario.checking.globalFreeze)
        var selected = try base.selectingChecks(scenario.checking, formalPropertyNames: Scenario.Machine.formalPropertyNames,
            behavior: scenario.behavior, symmetry: scenario.selectedSymmetry, fairnessProfile: scenario.selectedFairnessProfileName,
            view: scenario.selectedViewOperator, postcondition: scenario.postconditionName, publicActions: scenario.formalInteractions())
        selected.compiledValidation = (scenario.name, identity)
        return selected
    }

    package func render(validation name: String?, configuration: TLAStateProjection? = nil,
                        publicActions: [FormalPublicActionContract] = [],
                        refinementTargets: [String: CompiledRefinementLink] = [:],
                        sourceTargetPaths: [String: String] = [:],
                        derivingKeySymmetry: Bool = true, globalFreeze: GlobalFreeze? = nil) throws -> RenderedSpecification {
        let selection = try name.map { name in
            guard let index = behavior.validationScenarios.firstIndex(where: { $0.name == name }) else {
                throw CompiledValueType.diagnostic("validation", "unknown validation \(name)")
            }
            return (index, behavior.validationScenarios[index])
        }
        let scenario = selection?.1
        guard (scenario?.publicActionNames ?? []) == publicActions.map(\.name) else {
            throw CompiledValueType.diagnostic("validation.Expect", "selected expectations require matching typed interaction inputs")
        }
        if let configuration {
            guard scenario == nil, Set(configuration.entries.map { $0.token.description }) == Set(layout.parameters.map { $0.reference.name }) else {
                throw CompiledValueType.diagnostic("configuration", "supply the declared parameters exactly once or select a validation")
            }
        }
        // PlusCal export parses nested expressions even when the caller supplied only a configuration.
        let rendered = try AuthoredSwiftSource.withCompilerStack {
            try renderUnlinked(scenario: scenario, configuration: configuration,
                derivingKeySymmetry: derivingKeySymmetry, globalFreeze: globalFreeze)
        }
        var result = rendered.specification
        let bindings = rendered.bindings
        for refinement in generatedRefinements {
            var remaining = refinementTargets
            // A local declaration supplies a qualified path. Other references use their exact authored path.
            let targetPath = sourceTargetPaths[refinement.targetModelType] ?? refinement.targetModelType
            guard let target = remaining.removeValue(forKey: targetPath) else {
                throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                    path: "refinements." + refinement.name, expected: targetPath,
                    actual: remaining.isEmpty ? "no linked target" : remaining.keys.sorted().joined(separator: ", "),
                    nextSafeAction: "Supply the compiled source of the referenced model, including its enclosing declaration.")
            }
            let targetParameters = try target.program.layout.parameters.map { slot in
                guard let name = target.program.binderNames[slot.binder] else {
                    throw CompiledValueType.diagnostic("refinements." + refinement.name, "unresolved parameter " + slot.reference.name)
                }
                return (slot.reference.name, name)
            }
            let fields = target.program.layout.variables.compactMap { slot -> (String, String)? in
                if slot.declaration.origin == .source { return (slot.declaration.name, slot.formalName) }
                if target.includesControl, slot.declaration.origin == .programCounter { return (slot.formalName, slot.formalName) }
                return nil
            }
            func substitutions(_ rows: [CompiledGeneratedModelBinding], _ names: [(String, String)]) throws -> [(String, TLAExpressionSource)] {
                let formal = Dictionary(uniqueKeysWithValues: names)
                guard rows.count == formal.count, Set(rows.map(\.fieldName)) == Set(formal.keys) else {
                    throw CompilationDiagnostic(code: .incompleteRefinementMapping, stage: .rendering, path: "refinements." + refinement.name,
                        expected: "one mapping for each target field", actual: rows.map(\.fieldName).joined(separator: ", "),
                        nextSafeAction: "Map every abstract field exactly once.")
                }
                return try rows.map { (formal[$0.fieldName]!, try generatedModelOperand($0.value)) }
            }
            let mappedParameters = try substitutions(refinement.parameters, targetParameters)
            let mappedState = try substitutions(refinement.state, fields)
            let values = try refinement.parameters.map { binding in
                guard let key = TLAStateProjection.Token(validating: binding.fieldName) else {
                    throw TLAStateProjectionDiagnostic.invalidKey(path: binding.fieldName)
                }
                let value = try evaluateExportExpression(binding.value.expression, in: bindings)
                return TLAStateProjection.Entry(token: key, value: try value.rendered(using: layout))
            }
            let abstract = try target.program.render(validation: nil, configuration: TLAStateProjection(validating: values),
                refinementTargets: remaining, sourceTargetPaths: target.sourceTargetPaths, derivingKeySymmetry: false)
            result = try result.linkingRefinement(refinement.name, instance: refinement.instanceName,
                target: abstract, behavior: refinement.behavior, parameters: mappedParameters, state: mappedState)
        }
        guard let (index, scenario) = selection else { return result }
        if rendered.assumptionsOnly {
            result.compiledValidation = (scenario.name, identity)
            return result
        }
        var selected = try result.selectingChecks(
            .init(properties: Set(scenario.expectations.keys), checkDeadlock: scenario.deadlockExpectation != nil),
            formalPropertyNames: Dictionary(uniqueKeysWithValues: layout.properties.map { ($0.id, $0.formalName) }),
            behavior: scenario.behavior, symmetry: scenario.symmetry.map { "Symm\($0.variableName)" },
            fairnessProfile: scenario.fairnessProfileIndex.map { behavior.fairnessProfiles[$0].name },
            view: scenario.view.map { _ in "__SwiftTLAView\(index)" }, postcondition: scenario.postcondition?.name,
            publicActions: publicActions)
        selected.compiledValidation = (scenario.name, identity)
        return selected
    }

    private func evaluateExportExpression(_ expression: IRExpr, in bindings: CompiledBindings) throws -> CompiledValue {
        try IREvaluator(variableValues: [:], operators: .init(), functions: functions, bindings: bindings).evaluate(expression)
    }

    // Release the module and PlusCal rendering temporaries before descending into a refinement target.
    private func renderUnlinked(
        scenario: CompiledValidationScenario?, configuration: TLAStateProjection?, derivingKeySymmetry: Bool,
        globalFreeze: GlobalFreeze?
    ) throws -> (specification: RenderedSpecification, bindings: CompiledBindings, assumptionsOnly: Bool) {
        var bindings = CompiledBindings()
        var given: [BinderID: CompiledValue] = [:]
        var parameters: [(name: String, value: TLAValue)] = []
        var keys: [String: Set<TLAValue>] = [:]
        for parameter in layout.parameters {
            guard let name = binderNames[parameter.binder], let type = bindingTypes[parameter.binder] else {
                throw CompiledValueType.diagnostic("configuration.\(parameter.reference.name)", "missing configuration binding")
            }
            let value: CompiledValue
            if let expression = scenario?.bindings[parameter.binder] {
                value = try evaluateExportExpression(expression, in: bindings)
            } else if let token = TLAStateProjection.Token(validating: parameter.reference.name), let stored = configuration?.value(for: token) {
                value = CompiledValue(formal: stored)
            } else {
                throw CompiledValueType.diagnostic("configuration." + parameter.reference.name, "missing configuration binding")
            }
            bindings = bindings.binding(value, to: parameter.binder)
            given[parameter.binder] = value
            // A key type's set is bound below to exactly the keys the configuration holds, so a domain
            // over keys holds every configured value. A parameter without a domain is only given.
            if let domain = behavior.parameterDomains[parameter.binder], type.typeParameter == nil {
                let membership = IRExpr(operation: .in, resultType: .bool, children: [
                    .init(operation: .boundValue(parameter.binder), resultType: type, children: []), domain
                ])
                guard try evaluateExportExpression(membership, in: bindings) == .boolean(true) else {
                    throw CompiledValueType.diagnostic("configuration.\(name)", "value outside the declared domain")
                }
            }
            let rendered = try value.rendered(using: layout)
            parameters.append((name, rendered))
            Self.collectKeys(rendered, of: type, into: &keys)
        }
        for name in typeParameters {
            parameters.append((name, .set(keys[name, default: []])))
        }
        let module = try renderModule(globalFreeze: globalFreeze, givenParameters: given)
        func visit(_ parameters: ArraySlice<CompiledActionBinding>, _ scope: CompiledBindings, _ values: [TLAValue],
                   _ emit: ([TLAValue]) throws -> Void) throws {
            guard let binding = parameters.first else { try emit(values); return }
            let domain = try evaluateExportExpression(binding.domain, in: scope)
            guard case .set(let members) = domain else { throw EvalError.expected(.set, actual: [domain]) }
            for member in CompiledValue.sorted(members) {
                try visit(parameters.dropFirst(), scope.binding(member, to: binding.binder),
                          values + [try member.rendered(using: layout)], emit)
            }
        }
        var actions = module.renderedActions
        for id in module.symbolicActions {
            let action = self[id]
            let name = action.renderedName
            try visit(action.bindings[...], bindings, []) { values in
                actions.append(RenderedAction(sourceName: action.declaration.name, emittedBaseName: name, arguments: values,
                    renderedName: FormalActionCall(name: name, arguments: values).description))
            }
        }
        var obligations: [String: [_RenderedTemporalObligation]] = [:]
        for property in behavior.temporalProperties {
            guard let rows = module.temporalObligations[property.id] else { continue }
            let names = try property.bindings.map { binding in
                guard let name = module.temporalBindingNames[binding.binder] else {
                    throw CompiledValueType.diagnostic("export.temporal", "missing temporal binder")
                }
                return name
            }
            try visit(property.bindings[...], bindings, []) { values in
                let bindings = Array(zip(names, values))
                obligations[property.name, default: []] += try rows.map { row in
                    try bindings.reversed().reduce(row) { try $0.binding($1.0, to: $1.1) }
                }
            }
        }
        let plusCalDeclarations = try globalFreeze != nil && authoredAlgorithm != nil
            ? renderModule(globalFreeze: nil, givenParameters: given) : module
        func plusCal(_ profile: CompiledFairnessProfile?) throws -> Result<TLAModuleSource, CompilationDiagnostic>? {
            do {
                return try renderAuthoredPlusCal(declarations: plusCalDeclarations, fairnessProfile: profile,
                    givenParameters: given).map { .success($0) }
            } catch let diagnostic as CompilationDiagnostic { return .failure(diagnostic) }
        }
        var plusCalModule = try plusCal(nil)
        var profiles: [String: Result<TLAModuleSource, CompilationDiagnostic>] = [:]
        for profile in behavior.fairnessProfiles { profiles[profile.name] = try plusCal(profile) }
        let config = module.configuration
        var source = module.source
        // A model that declares its own symmetry, links a refinement or is a refinement's target keeps it;
        // an assumption module has no graph to reduce.
        let plusCalSources = ([plusCalModule] + Array(profiles.values)).compactMap { try? $0?.get() }
        var symmetry = derivingKeySymmetry && moduleMetadata.symmetrySets.isEmpty && refinements.isEmpty
            && generatedRefinements.isEmpty && !config.assumptionsOnly && !source.declaresConfiguredInt64
            ? DerivedKeySymmetry.derive(parameters: parameters, keys: keys, typeParameters: typeParameters,
                fixed: exportedModelValueNames, sources: ([source] + plusCalSources).map(\.text))
            : nil
        // The definitions read TLC's `Permutations`, so each module they join extends TLC, unless a name TLC
        // exports could clash with one of its own.
        func extendingTLC(_ module: TLAModuleSource) -> TLAModuleSource? {
            guard module.extends(StandardModule.tlc.rawValue) || DerivedKeySymmetry.words(in: module.text)
                .isDisjoint(with: StandardModule.tlc.exportedDeclarationNames) else { return nil }
            return module.extending(StandardModule.tlc.rawValue)
        }
        if symmetry != nil, extendingTLC(source) == nil || plusCalSources.contains(where: { extendingTLC($0) == nil }) {
            symmetry = nil
        }
        if let symmetry {
            // The PlusCal modules share the root's configuration, so they define the operator it selects.
            func adding(_ module: TLAModuleSource) throws -> TLAModuleSource {
                try (extendingTLC(module) ?? module).appending(symmetry.definitions)
            }
            func adding(_ result: Result<TLAModuleSource, CompilationDiagnostic>) throws -> Result<TLAModuleSource, CompilationDiagnostic> {
                guard case .success(let module) = result else { return result }
                return .success(try adding(module))
            }
            source = try adding(source)
            plusCalModule = try plusCalModule.map { try adding($0) }
            profiles = try profiles.mapValues { try adding($0) }
            if let classes = symmetry.classes { parameters.append(classes) }
        }
        func allModelValues(_ members: Set<TLAValue>) -> Bool {
            !members.isEmpty && members.allSatisfy {
                if case .constant = $0 { return true }
                return false
            }
        }
        func modelValueParameter(_ reference: ParameterReference) -> Bool {
            guard let slot = layout.parameters.first(where: { $0.reference == reference }),
                  let name = binderNames[slot.binder],
                  case .set(let members)? = parameters.first(where: { $0.name == name })?.value else { return false }
            return allModelValues(members)
        }
        let explicitSymmetries = moduleMetadata.symmetrySets.compactMap { symmetry -> String? in
            let supported = switch symmetry.domain {
            case .finite(let members): allModelValues(members)
            case .parameter(let reference): modelValueParameter(reference)
            case .independentParameters(let first, let second): modelValueParameter(first) && modelValueParameter(second)
            }
            return supported ? "Symm\(symmetry.variableName)" : nil
        }
        let result = try RenderedSpecification(_generatedModule: source,
            compilationIdentity: identity.value, declarations: config.declarations, _generatedConstants: module.constantValues,
            checkDeadlock: config.checkDeadlock, _generatedIntegerBitWidth: Int.bitWidth,
            _generatedIntrinsicInvariants: config.intrinsicInvariants, invariants: config.invariants,
            reachabilityProperties: config.reachabilityProperties, properties: config.properties, refinements: config.refinements,
            symmetry: explicitSymmetries + (symmetry.map { [$0.operatorName] } ?? []), _derivedSymmetry: symmetry?.operatorName,
            viewOperators: config.viewOperators, postconditionOperators: config.postconditionOperators,
            actions: actions, _generatedPlusCal: plusCalModule, _generatedPlusCalProfiles: profiles,
            _generatedPlusCalInitialSelection: plusCalInitialSelectionNames,
            _assumptionsOnly: config.assumptionsOnly, _behaviorSpecificationName: config.specificationName,
            _generatedParameters: parameters, _generatedImports: try module.imports.map { file in
                guard let owner = module.importedOwnership.first(where: { $0.moduleName == file.name }) else {
                    throw CompiledValueType.diagnostic("export.imports", "missing ownership of \(file.name)")
                }
                return (file.name, file.tla, owner.structuralPath)
            }, _generatedDependencies: module.dependencies.map { ($0.importingModule, $0.importedModule, $0.structuralPath) },
            _generatedFairnessProfileOperators: Dictionary(uniqueKeysWithValues: behavior.fairnessProfiles.map { ($0.name, $0.operatorName) }),
            _generatedInitialEvaluationFailure: module.initialEvaluationFailure,
            _generatedInitialEvaluationFailureRecord: module.initialEvaluationFailureRecord,
            _generatedActionFailureOperators: module.actionFailureOperators,
            _generatedOrderedActionFailures: module.orderedActionFailures.mapValues { $0.map { ($0.predicate, $0.operation, $0.operands) } },
            _generatedTemporalObligations: obligations)
        return (result, bindings, config.assumptionsOnly)
    }
}

extension IRProgram {
    /// The values of each key type that `value`, of type `type`, holds.
    static func collectKeys(_ value: TLAValue, of type: CompiledValueType, into keys: inout [String: Set<TLAValue>]) {
        var pending = [(value, type)]
        while let (value, type) = pending.popLast() {
            switch (type, value) {
            case (.parameter(let name), _): keys[name, default: []].insert(value)
            case (.set(let element), .set(let members)): pending += members.map { ($0, element) }
            case (.array(let element), .tuple(let members)): pending += members.map { ($0, element) }
            case (.tuple(let elements), .tuple(let members)): pending += zip(members, elements).map { ($0, $1) }
            case (.dictionary(let key, let element), .function(let entries)):
                pending += entries.flatMap { [($0.key, key), ($0.value, element)] }
            default: break
            }
        }
    }
}
