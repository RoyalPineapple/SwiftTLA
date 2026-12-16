import Foundation
import Crypto
import SwiftTLA

extension TLASpec {
    func validateSourceDeclarationNames() throws {
        if let diagnostic = diagnostics.first { throw diagnostic }
        guard name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            throw CompilationDiagnostic(
                code: .emptySpecificationName,
                stage: .validation,
                path: "specification.name",
                expected: "a non-empty specification name",
                actual: name,
                nextSafeAction: "Give the specification a stable name, then compile again."
            )
        }
        guard isTLADeclarationName(name) else {
            throw CompilationDiagnostic(
                code: .invalidSpecificationName,
                stage: .validation,
                path: "specification.name",
                expected: "a formal module identifier that is not a reserved word",
                actual: name,
                nextSafeAction: "Use an ASCII identifier that is not reserved by TLA+ or PlusCal."
            )
        }

        func requireDeclaration(_ value: String, kind: String, path: String) throws {
            guard isTLADeclarationName(value) else {
                throw CompilationDiagnostic(
                    code: .invalidFormalDeclaration,
                    stage: .validation,
                    path: path,
                    expected: "a formal identifier that is not a reserved word",
                    actual: "invalid \(kind) name '\(value)'",
                    nextSafeAction: "Use an ASCII identifier that is not reserved by TLA+."
                )
            }
        }

        let declarationGroups: [([String], String, String)] = [
            // A variable the compiler adds is checked under the formal name it is exported with.
            (variables.map { $0.origin == .compiler ? $0.tlaName ?? $0.name : $0.name }, "variable", "variables"),
            (constants.map(\.name), "constant", "constants"),
            (namedPostconditions.map(\.name), "postcondition", "postconditions"),
            (invariants.map(\.name), "invariant", "invariants"),
            (reachabilityProperties.map(\.name), "reachability property", "reachabilityProperties"),
            (temporalProperties.map(\.name), "temporal property", "temporalProperties"),
            (recursiveFuncs.map(\.name), "recursive operator", "recursiveFunctions"),
            (formalOperatorDefinitions.map(\.name), "formal operator", "formalOperators"),
            (moduleInstances.map(\.name), "module instance", "moduleInstances"),
            (refinements.map(\.name), "refinement", "refinements"),
            (generatedModelInstances.map(\.name), "generated model instance", "generatedModelInstances"),
            (generatedRefinements.map(\.name), "generated refinement", "generatedRefinements")
        ]

        for (names, kind, path) in declarationGroups {
            for (index, declaration) in names.enumerated() {
                try requireDeclaration(declaration, kind: kind, path: "\(path)[\(index)].name")
            }
        }

        for (configurationIndex, configuration) in importConfigurations.enumerated() {
            try requireDeclaration(
                configuration.moduleName,
                kind: "module",
                path: "importConfigurations[\(configurationIndex)].moduleName"
            )
            for (replacementIndex, replacement) in configuration.replacements.enumerated() {
                for (value, field) in [(replacement.operatorName, "operatorName"), (replacement.definitionName, "definitionName")] {
                    try requireDeclaration(
                        value,
                        kind: "module replacement",
                        path: "importConfigurations[\(configurationIndex)].replacements[\(replacementIndex)].\(field)"
                    )
                }
            }
        }
    }
}

extension TLASpec {
    /// Validates and identifies this specification before it reaches a formal
    /// consumer. Structural module linking is added to this gate by the linker.
    /// A specification built at run time is not an export input: a model reaches TLA+ through its Swift
    /// source (`CompiledModel`), so this gate is for the package's own compiler and tests.
    package func compile() throws -> LoweredModule {
        try validateSourceDeclarationNames()
        // Pass 2, desugar; passes 3 and 4, link and lower, in `compileLowered`.
        return try loweredSourceModel().compileLowered()
    }

    private func compileLowered() throws -> LoweredModule {
        let closure = try ModuleLinker.resolve(root: self)
        for entry in closure.entries where entry.id != closure.root.id {
            try entry.module.validateSourceDeclarationNames()
        }
        var compiledModules: [CompiledModule] = []
        var modelValues: Set<String> = []
        var exportedOperators: [String: [String: String]] = [:]
        let moduleDeclarations = Set(closure.entries.flatMap { $0.module.renderedDeclarationNames() })
        for entry in closure.entries {
            let source = try entry.id == closure.root.id ? self : entry.module.loweredSourceModel()
            let context = try closure.planContext(for: entry)
            let visible = source.importedOperatorNames(in: closure, exports: exportedOperators, instances: [])
            let compiled = try source.compileModule(in: context.closure,
                incomingModuleParameters: context.incomingModuleParameters, importedOperatorNames: visible,
                moduleDeclarations: moduleDeclarations, knownModelValues: modelValues)
            exportedOperators[entry.module.name] = compiled.bindings.sourceOperators.mapValues {
                compiled.bindings.operatorName($0)!
            }
            compiledModules.append(compiled)
            modelValues.formUnion(compiled.metadata.modelValueNames)
        }
        let instanceNamespaces = Set(compiledModules.flatMap { $0.layout.moduleInstances.map(\.namespace) })
        var unavailable = moduleDeclarations.subtracting(instanceNamespaces).union(modelValues)
        for compiled in compiledModules {
            unavailable.formUnion(compiled.metadata.constants.map(\.name))
            unavailable.formUnion(compiled.metadata.formalParameters.map(\.name))
            unavailable.formUnion(compiled.bindings.operatorNames.values)
            unavailable.formUnion(compiled.bindings.binders.values)
            unavailable.formUnion(compiled.layout.variables.map(\.formalName))
            unavailable.formUnion(compiled.layout.actions.map(\.renderedName))
            unavailable.formUnion(compiled.layout.properties.map(\.formalName))
            unavailable.formUnion((compiled.metadata.extendsModules + [.finiteSets, .sequences]
                + (compiled.metadata.symmetrySets.isEmpty ? [] : [.tlc])).flatMap(\.exportedDeclarationNames))
            unavailable.formUnion(compiled.requiredStandardModules.flatMap(\.exportedDeclarationNames))
            unavailable.formUnion(compiled.metadata.symmetrySets.map { "Symm\($0.variableName)" })
            unavailable.formUnion(compiled.semantics.formalModuleReplacements.map(\.definitionName))
            unavailable.formUnion(compiled.semantics.behavior.fairnessProfiles.map(\.operatorName))
            unavailable.formUnion(compiled.generatedRefinements.map(\.instanceName))
            for view in compiled.semantics.behavior.validationViews { unavailable.insert("__SwiftTLAView\(view.index)") }
            unavailable.formUnion(compiled.semantics.behavior.validationPostconditions.map(\.name))
        }
        var instanceReservations = unavailable.union(tlaPredefinedIdentifierNames)
            .union(["Init", "Next", "Spec", "vars", "StateConstraint", "ActionConstraint", "Terminating"])
        unavailable.formUnion(instanceReservations)
        unavailable.formUnion(instanceNamespaces)
        // Allocate after every module's bindings and values are known to avoid alias capture.
        for index in compiledModules.indices {
            compiledModules[index].layout.resolveModuleInstanceNames(reserving: instanceReservations, avoiding: &unavailable)
            instanceReservations.formUnion(compiledModules[index].layout.moduleInstances.map(\.formalName))
        }
        exportedOperators.removeAll(keepingCapacity: true)
        for index in compiledModules.indices {
            let compiled = compiledModules[index]
            var names = compiled.bindings.operatorNames
            for (source, rendered) in closure.entries[index].module.importedOperatorNames(in: closure,
                exports: exportedOperators, instances: compiled.layout.moduleInstances) {
                if let operation = compiled.bindings.sourceOperators[source] { names[operation] = rendered }
            }
            let owned = Array(compiled.semantics.operators.formalDefinitionIDs.prefix(compiled.metadata.formalDefinitionCount))
                + Array(compiled.semantics.operators.recursiveFunctionIDs.prefix(compiled.metadata.recursiveFunctionCount))
            for operation in owned where modelValues.contains(names[operation]!) {
                let name = StateExpr.freshBoundName(names[operation]!, avoiding: unavailable)
                names[operation] = name
                unavailable.insert(name)
            }
            compiledModules[index].bindings = .init(operatorNames: names, binders: compiled.bindings.binders,
                sourceOperators: compiled.bindings.sourceOperators)
            exportedOperators[compiled.metadata.name] = compiled.bindings.sourceOperators.mapValues { names[$0]! }
        }
        let module = compiledModules.removeLast()
        let imports = compiledModules
        let layout = module.layout
        let semantics = module.semantics
        let identity = folding(module.foldedInitializations).compilationIdentity
        let provenance = TLAModuleBundle.Provenance.compiled(
            identity: identity,
            ownership: closure.entries.map {
                .init(moduleName: $0.module.name, owningRoot: $0.owningRoot, structuralPath: $0.structuralPath)
            },
            dependencies: closure.edges.map {
                .init(importingModule: $0.fromModule, importedModule: $0.toModule, structuralPath: $0.structuralPath)
            }
        )
        let description = CompilationDescription(
            name: name,
            identity: identity,
            parameters: layout.parameters.map {
                .init(name: $0.reference.name, displayName: $0.reference.displayLabel ?? $0.reference.name)
            },
            variables: layout.variables.map {
                .init(name: $0.declaration.name, displayName: $0.displayLabel ?? $0.declaration.name,
                    sourceOffset: $0.declaration.sourceOffset)
            },
            actions: layout.actions.map {
                .init(
                    name: $0.declaration.name,
                    renderedName: $0.renderedName,
                    sourceOffset: $0.declaration.sourceOffset
                )
            },
            algorithms: sourceAlgorithms.map {
                .init(name: $0.model.name, displayName: $0.model.displayLabel ?? $0.model.name)
            },
            invariants: layout.stateProperties.filter { $0.declaration.kind == .invariant }.map(\.declaration.name),
            reachabilityProperties: layout.stateProperties.filter { $0.declaration.kind == .reachability }.map(\.declaration.name),
            temporalProperties: layout.temporalProperties.map(\.declaration.name),
            refinements: (layout.refinementProperties + layout.generatedRefinementProperties).map(\.declaration.name),
            stateConstraint: semantics.behavior.constraint.map { _ in "StateConstraint" },
            actionConstraint: semantics.behavior.actionConstraint.map { _ in "ActionConstraint" },
            procedures: layout.procedures.map {
                .init(
                    algorithm: $0.algorithm,
                    name: $0.name,
                    sourceOffset: $0.sourceOffset
                )
            },
            controlLocations: layout.controlLocations.map {
                .init(
                    owner: $0.owner.description,
                    sourceName: $0.sourceName,
                    renderedName: $0.renderedName,
                    sourceOffset: nil
                )
            },
            imports: closure.entries.filter { $0.id != closure.root.id }.map {
                .init(
                    name: $0.module.name,
                    owningRoot: $0.owningRoot,
                    structuralPath: $0.structuralPath
                )
            }
        )
        return LoweredModule(description: description, module: module, imports: imports, provenance: provenance)
    }

    private func importedOperatorNames(in closure: ModuleLinker,
        exports: [String: [String: String]], instances: [CompiledModuleInstanceLayout]) -> [String: String] {
        var visible: [String: String] = [:]
        for edge in closure.edges where edge.fromModule == name {
            for (source, rendered) in exports[edge.toModule, default: [:]] {
                if case .namedInstance(let namespace, _) = edge.kind {
                    let formalName = instances.first { $0.namespace == namespace }?.formalName ?? namespace
                    visible["\(namespace)!\(source)"] = "\(formalName)!\(rendered)"
                } else {
                    visible[source] = rendered
                }
            }
        }
        return visible
    }

    private func compileModule(
        in closure: ModuleLinker,
        incomingModuleParameters: [FormalModuleReplacement],
        importedOperatorNames: [String: String],
        moduleDeclarations: Set<String>,
        knownModelValues: Set<String>
    ) throws -> CompiledModule {
        try validateUnique(variables.map(\.name), code: .duplicateVariable, path: "variables")
        try validateUnique(actions.map(\.name), code: .duplicateAction, path: "actions")
        try validateUnique(invariants.map(\.name), code: .duplicateInvariant, path: "invariants")
        try validateUnique((invariants + reachabilityProperties).map(\.name) + temporalProperties.map(\.name),
            code: .duplicateInvariant, path: "properties")
        try validateSymmetryDeclarations()
        try validateRefinements()
        try validateGeneratedRefinements()
        let definitionOrder = try orderedDirectDefinitions()
        var layout = DeclTable(source: self)
        var formalControlNames: Set<String> = []
        if let duplicate = layout.controlLocations.map(\.formalName).first(where: {
            !formalControlNames.insert($0).inserted
        }) {
            throw CompilationDiagnostic(
                code: .invalidControlLocationEncoding,
                stage: .lowering,
                path: "algorithm.controlLocations",
                expected: "a distinct formal value for every control location",
                actual: "multiple control locations encode as '\(duplicate)'",
                nextSafeAction: "Report this compiler defect; no generated output is safe to use."
            )
        }
        var lowerer = Lowerer(
            spec: self, closure: closure, layout: layout,
            incomingModuleParameters: incomingModuleParameters, importedOperatorNames: importedOperatorNames
        )
        var semantics = try lowerer.lower(spec: self)
        let preferredStart = try self.preferredStart?.map { start in
            (field: start.field, value: CompiledValue(formal:
                try lowerer.closedValue(start.value, at: "variables.\(start.field).preferredStart")))
        }
        let authoredAlgorithm: (plan: CompiledAuthoredPlusCalAlgorithmPlan, declarations: AuthoredPlusCalDeclarationOrder)?
        if sourceAlgorithms.count == 1, let plan = authoredPlusCalAlgorithmPlan {
            authoredAlgorithm = (try lowerer.authoredPlusCalPlan(plan), try AuthoredPlusCalDeclarationOrder(source: self))
        } else {
            authoredAlgorithm = nil
        }
        let refinements = try compiledRefinements(lowerer: &lowerer, layout: layout, semantics: semantics)
        let compiledGenerated = try compiledGeneratedRefinements(
            lowerer: &lowerer, layout: layout, semantics: semantics)
        semantics.operators = lowerer.operators
        semantics.operators.resolveDependencies()
        let parameterVariables = Dictionary(uniqueKeysWithValues:
            (authoredAlgorithm?.plan.procedures ?? []).flatMap { zip($0.parameters, $0.parameterVariables) })
        let standardModules = Set(extendsModules + [.finiteSets, .sequences]
            + (symmetrySets.isEmpty ? [] : [.tlc])).union(lowerer.requiredStandardModules)
        let importedNames = Set(standardModules.flatMap(\.exportedDeclarationNames))
        if !namedPostconditions.isEmpty {
            let declared = renderedDeclarationNames().union(importedNames).union(knownModelValues)
                .union(layout.parameters.map { $0.reference.tlaName ?? $0.reference.name })
                .union(["Init", "Next", "Spec", "vars", "StateConstraint", "ActionConstraint", "Terminating"])
            if let collision = namedPostconditions.first(where: { declared.contains($0.name) }) {
                throw exactNameDiagnostic("postconditions." + collision.swiftName, collision.name)
            }
        }
        var operatorReservations = Set(constants.map(\.name))
        operatorReservations.formUnion(formalParameters.map(\.name))
        operatorReservations.formUnion(moduleInstances.map(\.name))
        operatorReservations.formUnion(generatedModelInstances.map(\.name))
        operatorReservations.formUnion(symmetrySets.map { "Symm\($0.variableName)" })
        operatorReservations.formUnion(incomingModuleParameters.map(\.operatorName))
        operatorReservations.formUnion(semantics.behavior.fairnessProfiles.map(\.operatorName))
        operatorReservations.formUnion(["Init", "Next", "Spec", "vars"])
        operatorReservations.formUnion(tlaPredefinedIdentifierNames)
        if authoredAlgorithm != nil { operatorReservations.insert("Terminating") }
        if semantics.behavior.constraint != nil { operatorReservations.insert("StateConstraint") }
        if semantics.behavior.actionConstraint != nil { operatorReservations.insert("ActionConstraint") }
        for view in semantics.behavior.validationViews { operatorReservations.insert("__SwiftTLAView\(view.index)") }
        operatorReservations.formUnion(semantics.behavior.validationPostconditions.map(\.name))
        operatorReservations.formUnion(knownModelValues)
        // A requested parameter name owns the TLA symbol. The model value keeps
        // its name in data and gets a separate declaration for use in expressions.
        let aliasedModelValues = lowerer.modelValueNames.intersection(layout.parameters.compactMap {
            $0.reference.tlaName
        }).subtracting(knownModelValues)
        let bindings = lowerer.bindings(reserving: importedNames.union(knownModelValues), operatorReservations: operatorReservations,
            avoiding: moduleDeclarations, aliasingModelValues: aliasedModelValues)
        var occupied = renderedDeclarationNames(includingActions: false, includingVariables: false, includingProperties: false)
            .union(importedNames)
            .union(tlaPredefinedIdentifierNames)
            .union(lowerer.modelValueNames).union(knownModelValues)
            .union(bindings.binders.filter { parameterVariables[$0.key] == nil }.values)
            .union(bindings.operatorNames.values)
            .union(symmetrySets.map { "Symm\($0.variableName)" })
            .union(incomingModuleParameters.map(\.operatorName))
            .union(generatedModelInstances.map(\.name))
            .union(semantics.behavior.fairnessProfiles.map(\.operatorName))
        for view in semantics.behavior.validationViews { occupied.insert("__SwiftTLAView\(view.index)") }
        occupied.formUnion(semantics.behavior.validationPostconditions.map(\.name))
        if semantics.behavior.constraint != nil { occupied.insert("StateConstraint") }
        if semantics.behavior.actionConstraint != nil { occupied.insert("ActionConstraint") }
        var propertyReservations = occupied
        if authoredAlgorithm != nil { propertyReservations.insert("Terminating") }
        layout.resolvePropertyNames(reserving: propertyReservations, directBehavior: sourceAlgorithms.isEmpty)
        occupied.insert(layout.specificationName)
        let propertyNames = Dictionary(uniqueKeysWithValues: layout.properties.map { ($0.id, $0.formalName) })
        semantics.behavior.resolvePropertyNames(propertyNames)
        let resolvedRefinements = refinements.map {
            CompiledRefinement(id: $0.id, name: propertyNames[$0.id]!, instance: $0.instance,
                operator: $0.operator, abstract: $0.abstract, variableMappings: $0.variableMappings)
        }
        let resolvedGenerated = compiledGenerated.map {
            CompiledGeneratedModelRefinement(id: $0.id, name: propertyNames[$0.id]!, instanceName: $0.instanceName,
                targetModelType: $0.targetModelType, destination: $0.destination,
                behavior: $0.behavior, parameters: $0.parameters, state: $0.state)
        }
        occupied.formUnion(propertyNames.values)
        var variableReservations = occupied
        if authoredAlgorithm != nil { variableReservations.insert("Terminating") }
        let nameRequests = parameters.map { ($0.reference.name, $0.reference.tlaName) }
            + variables.map { ($0.name, $0.tlaName) }
        if nameRequests.contains(where: { $0.1 != nil }) {
            let declarationsByName = Dictionary(grouping: nameRequests, by: { $0.1 ?? $0.0 })
            let otherDeclarations = renderedDeclarationNames(includingVariables: false)
            for (swiftName, request) in nameRequests {
                guard let request else { continue }
                guard isTLADeclarationName(request), tlaDeclarationStem(request) == request,
                      !operatorReservations.contains(request),
                      declarationsByName[request]?.count == 1, !otherDeclarations.contains(request) else {
                    let owners = declarationsByName[request]?.map { $0.0 }.joined(separator: ", ") ?? swiftName
                    throw exactNameDiagnostic(owners, request)
                }
            }
        }
        layout.resolveVariableNames(reserving: variableReservations)
        for (source, allocated) in zip(variables, layout.variables) {
            if let request = source.tlaName, request != allocated.formalName {
                throw exactNameDiagnostic(source.name, request)
            }
        }
        for parameter in layout.parameters {
            if let request = parameter.reference.tlaName, bindings.binders[parameter.binder] != request {
                throw exactNameDiagnostic(parameter.reference.name, request)
            }
        }
        let parameterNames = parameterVariables.mapValues { layout.variables[$0.ordinal].formalName }
        let resolvedBindings = CompiledBindingTable(operatorNames: bindings.operatorNames,
            binders: bindings.binders.merging(parameterNames) { _, name in name },
            sourceOperators: bindings.sourceOperators)
        occupied.formUnion(layout.variables.map(\.formalName))
        let directNext = layout.actions.count == 1 && layout.actions[0].renderedName == "Next"
            && semantics.behavior.actions.count == 1
            && semantics.behavior.actions[0].bindings.isEmpty && !occupied.contains("Next")
        // Model values and generated operator/binder names are complete only after lowering.
        var actionReservations = occupied
        if authoredAlgorithm != nil, !layout.actions.contains(where: \.isTermination) {
            actionReservations.insert("Terminating")
        }
        layout.resolveActionNames(reserving: actionReservations, preservingDirectNext: directNext)
        try validateAuthoredProperties(algorithm: authoredAlgorithm?.plan, layout: layout)
        let constantReservations = occupied.subtracting(constants.map(\.name))
            .union(importedNames).union(tlaPredefinedIdentifierNames)
            .union(lowerer.modelValueNames).union(knownModelValues)
            .union(formalParameters.map(\.name)).union(resolvedBindings.binders.values)
            .union(resolvedBindings.operatorNames.values).union(layout.actions.map(\.renderedName))
            .union(layout.properties.map(\.formalName)).union(layout.variables.map(\.formalName))
            .union(["Init", "Next", "Spec", "vars"])
            .union(authoredAlgorithm == nil ? [] : ["Terminating"])
        return CompiledModule(
            metadata: .init(source: self, modelValueNames: lowerer.modelValueNames,
                reserving: constantReservations, aliasingModelValues: aliasedModelValues),
            layout: layout, bindings: resolvedBindings, semantics: semantics,
            refinements: resolvedRefinements, generatedRefinements: resolvedGenerated,
            authoredAlgorithm: authoredAlgorithm,
            requiredStandardModules: lowerer.requiredStandardModules,
            definitionsBeforeInstances: definitionOrder.beforeInstances,
            definitionsAfterInstances: definitionOrder.afterInstances,
            foldedInitializations: lowerer.foldedInitializations,
            preferredStart: preferredStart
        )
    }

    /// Resolve declaration order before a renderer consumes the compiled module.
    private func orderedDirectDefinitions() throws -> (beforeInstances: [Int], afterInstances: [Int]) {
        let definitions = formalOperatorDefinitions
        try validateUnique(definitions.map(\.name), code: .duplicateRenderedModuleDefinition, path: "definitions")
        let instanceNames = Set(moduleInstances.map(\.name))
        let declaredNames = instanceNames.union(definitions.map(\.name))
        for definition in definitions {
            for dependency in definition.plusCalDependencies where !declaredNames.contains(dependency) {
                throw CompilationDiagnostic(
                    code: .unresolvedDirectModuleDependency,
                    stage: .linking,
                    path: "definitions.\(definition.name).dependencies.\(dependency)",
                    expected: "a definition or INSTANCE declared by this module",
                    actual: "no declaration named '\(dependency)'",
                    nextSafeAction: "Declare the dependency or remove it from dependsOn, then compile again."
                )
            }
        }
        // Definitions are numbered from one in declaration order. A dependency on an instance is met once the
        // instances are declared, so it only moves the definition to the second group.
        let numbers = Dictionary(uniqueKeysWithValues: definitions.enumerated().map { ($1.name, $0 + 1) })
        let order = try ExportGraph.definitionOrder(
            dependencies: definitions.map { definition in
                definition.plusCalDependencies.filter { !instanceNames.contains($0) }.compactMap { numbers[$0] }
            },
            readsInstance: definitions.map { !instanceNames.isDisjoint(with: $0.plusCalDependencies) })
        guard order.unplaced.isEmpty else {
            throw CompilationDiagnostic(
                code: .cyclicDirectModuleDependency,
                stage: .linking,
                path: "definitions",
                expected: "an acyclic declaration dependency graph",
                actual: order.unplaced.map { definitions[$0 - 1].name }.joined(separator: ", "),
                nextSafeAction: "Break the declaration cycle, then compile again."
            )
        }
        return (order.beforeInstances.map { $0 - 1 }, order.afterInstances.map { $0 - 1 })
    }

    private func validateUnique(
        _ names: [String],
        code: CompilationDiagnostic.Code,
        path: String
    ) throws {
        var seen: Set<String> = []
        for name in names where !seen.insert(name).inserted {
            throw CompilationDiagnostic(
                code: code,
                stage: .validation,
                path: "\(path).\(name)",
                expected: "one declaration named '\(name)'",
                actual: "multiple declarations named '\(name)'",
                nextSafeAction: "Rename or remove the duplicate declaration, then compile again."
            )
        }
    }

    private func validateRefinements() throws {
        try validateUnique(refinements.map(\.name), code: .duplicateRefinement, path: "refinements")
        var linkedInstances: Set<String> = []
        let declarationNames = Set(formalOperatorDefinitions.map(\.name))
            .union(invariants.map(\.name))
            .union(reachabilityProperties.map(\.name))
            .union(temporalProperties.map(\.name))
            .union(recursiveFuncs.map(\.name))
        for refinement in refinements {
            guard linkedInstances.insert(refinement.instance.namespace).inserted else {
                throw CompilationDiagnostic(
                    code: .duplicateRefinement,
                    stage: .linking,
                    path: "refinements.\(refinement.name).instance",
                    expected: "one refinement declaration for each module instance",
                    actual: "a second refinement for \(refinement.instance.namespace)",
                    nextSafeAction: "Keep one refinement mapping for that instance."
                )
            }
            guard !refinement.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw CompilationDiagnostic(
                    code: .invalidRefinementName,
                    stage: .validation,
                    path: "refinements",
                    expected: "a non-empty refinement name",
                    actual: "an empty name",
                    nextSafeAction: "Name the refinement, then compile again."
                )
            }
            guard !declarationNames.contains(refinement.name) else {
                throw CompilationDiagnostic(
                    code: .duplicateRefinement,
                    stage: .validation,
                    path: "refinements.\(refinement.name)",
                    expected: "a refinement name distinct from other module declarations",
                    actual: "a duplicate declaration named \(refinement.name)",
                    nextSafeAction: "Rename the refinement or the conflicting declaration, then compile again."
                )
            }
            guard let instance = moduleInstances.first(where: refinement.instance.resolves) else {
                throw CompilationDiagnostic(
                    code: .unresolvedRefinementInstance,
                    stage: .linking,
                    path: "refinements.\(refinement.name).instance",
                    expected: "a directly declared module instance",
                    actual: "no matching instance",
                    nextSafeAction: "Declare the referenced Instance in this specification, then compile again."
                )
            }
            let target: String
            switch refinement.operator {
            case .spec: target = "Spec"
            case .liveSpec, .liveSpecEquals:
                throw CompilationDiagnostic(
                    code: .unsupportedRefinementTarget,
                    stage: .validation,
                    path: "refinements.\(refinement.name).target",
                    expected: "a locally checked refinement target",
                    actual: "\(refinement.operator) requires temporal refinement checking",
                    nextSafeAction: "Use a .spec refinement."
                )
            }
            let targetModel = try instance.module.loweredSourceModel()
            let targetClosure = try ModuleLinker.resolve(root: targetModel)
            let exportsTarget: Bool
            switch refinement.operator {
            case .spec:
                exportsTarget = !targetModel.variables.isEmpty || !targetModel.actions.isEmpty
                    || targetClosure.linkedOperators.formalOperatorDefinitions.contains(where: { $0.name == target })
            case .liveSpec, .liveSpecEquals:
                exportsTarget = false
            }
            guard exportsTarget else {
                throw CompilationDiagnostic(
                    code: .unresolvedRefinementTarget,
                    stage: .linking,
                    path: "refinements.\(refinement.name).target",
                    expected: "the instance module to export \(target)",
                    actual: "\(instance.module.name) does not export \(target)",
                    nextSafeAction: "Declare a typed Spec target in \(instance.module.name), then compile again."
                )
            }
            let targets = targetModel.formalParameters.map(\.name) + targetModel.variables.map(\.name)
            let mapped = refinement.mappings.map(\.target)
            var seenMappings: Set<String> = []
            if let duplicate = mapped.first(where: { !seenMappings.insert($0).inserted }) {
                throw CompilationDiagnostic(
                    code: .duplicateRefinementMapping,
                    stage: .validation,
                    path: "refinements.\(refinement.name).mappings.\(duplicate)",
                    expected: "one mapping for each abstract declaration",
                    actual: "multiple mappings for \(duplicate)",
                    nextSafeAction: "Keep one mapping for that abstract declaration, then compile again."
                )
            }
            if let unknown = mapped.first(where: { !targets.contains($0) }) {
                throw CompilationDiagnostic(
                    code: .unknownRefinementMappingTarget,
                    stage: .binding,
                    path: "refinements.\(refinement.name).mappings.\(unknown)",
                    expected: "a variable or parameter declared by \(targetModel.name)",
                    actual: "an undeclared refinement target",
                    nextSafeAction: "Map a declaration exported by the abstract module, then compile again."
                )
            }
            if Set(mapped) != Set(targets) {
                let missing = targets.filter { !mapped.contains($0) }
                throw CompilationDiagnostic(
                    code: .incompleteRefinementMapping,
                    stage: .binding,
                    path: "refinements.\(refinement.name).mappings",
                    expected: "mappings for \(targets.joined(separator: ", "))",
                    actual: missing.isEmpty ? "a non-total mapping" : "missing \(missing.joined(separator: ", "))",
                    nextSafeAction: "Map every abstract variable and formal parameter, then compile again."
                )
            }
            guard instance.arguments.isEmpty else {
                throw CompilationDiagnostic(
                    code: .invalidRefinementParameterMapping,
                    stage: .linking,
                    path: "refinements.\(refinement.name).instance",
                    expected: "an Instance without substitutions",
                    actual: "INSTANCE substitutions duplicate the refinement mapping",
                    nextSafeAction: "Move every substitution into Refinement."
                )
            }
        }
    }

    private func validateGeneratedRefinements() throws {
        try validateUnique(generatedModelInstances.map(\.name), code: .duplicateRefinement,
            path: "generatedModelInstances")
        try validateUnique(generatedRefinements.map(\.name), code: .duplicateRefinement,
            path: "generatedRefinements")
        let occupied = Set(variables.map(\.name) + actions.map(\.name) + invariants.map(\.name)
            + reachabilityProperties.map(\.name) + temporalProperties.map(\.name)
            + formalOperatorDefinitions.map(\.name) + recursiveFuncs.map(\.name)
            + moduleInstances.map(\.name) + refinements.map(\.name))
        for instance in generatedModelInstances {
            guard !occupied.contains(instance.name), !instance.targetModelType.isEmpty else {
                throw CompilationDiagnostic(code: .duplicateRefinement, stage: .validation,
                    path: "generatedModelInstances.\(instance.name)",
                    expected: "a distinct bound generated-model type and instance",
                    actual: instance.targetModelType,
                    nextSafeAction: "Use a distinct let-bound generated model instance.")
            }
            try validateUnique(instance.fieldBindings.map(\.fieldName),
                code: .duplicateRefinementMapping, path: "generatedModelInstances.\(instance.name).bindings")
        }
        let instanceNames = Set(generatedModelInstances.map(\.name))
        for refinement in generatedRefinements {
            guard !occupied.contains(refinement.name), !instanceNames.contains(refinement.name) else {
                throw CompilationDiagnostic(code: .duplicateRefinement, stage: .validation,
                    path: "generatedRefinements.\(refinement.name)",
                    expected: "a property identity distinct from other declarations",
                    actual: refinement.name,
                    nextSafeAction: "Use a distinct let binding for the refinement.")
            }
            guard instanceNames.contains(refinement.instanceName) else {
                throw CompilationDiagnostic(code: .unresolvedRefinementInstance, stage: .linking,
                    path: "generatedRefinements.\(refinement.name).instance",
                    expected: "a registered generated-model Instance",
                    actual: refinement.instanceName,
                    nextSafeAction: "Register the bound Instance before its Refinement.")
            }
            try validateUnique(refinement.fieldMappings.map(\.fieldName),
                code: .duplicateRefinementMapping, path: "generatedRefinements.\(refinement.name).mappings")
        }
    }

    private func compiledGeneratedRefinements(
        lowerer: inout Lowerer,
        layout: DeclTable,
        semantics: CompiledSemantics
    ) throws -> [CompiledGeneratedModelRefinement] {
        try zip(generatedRefinements, layout.generatedRefinementProperties).map { refinement, property in
            guard let instance = generatedModelInstances.first(where: { $0.name == refinement.instanceName }) else {
                throw CompilationDiagnostic(code: .unresolvedRefinementInstance, stage: .linking,
                    path: "generatedRefinements.\(refinement.name).instance",
                    expected: "a registered generated-model Instance", actual: refinement.instanceName,
                    nextSafeAction: "Register the bound Instance before its Refinement.")
            }
            let parameters = try instance.fieldBindings.map { binding in
                let expression = try lowerer.refinementExpression(binding.source,
                    at: "generatedModelInstances.\(instance.name).bindings.\(binding.fieldName)")
                let requirements = expression.stateRequirements(operators: lowerer.operators)
                guard requirements.variables.isEmpty && !requirements.requiresCompleteState else {
                    throw CompilationDiagnostic(code: .stateDependentRefinementParameter, stage: .binding,
                        path: "generatedModelInstances.\(instance.name).bindings.\(binding.fieldName)",
                        expected: "a state-independent abstract configuration value",
                        actual: "an expression that reads concrete model state",
                        nextSafeAction: "Bind the abstract parameter from concrete configuration only.")
                }
                return CompiledGeneratedModelBinding(fieldName: binding.fieldName,
                    value: .init(expression: expression, operators: lowerer.operators,
                        actionDependencies: semantics.behavior.enabledActionDependencies), projected: binding.projected,
                    expectedType: binding.valueType)
            }
            let state = try refinement.fieldMappings.map { mapping in
                let expression = try lowerer.refinementExpression(mapping.source,
                    at: "generatedRefinements.\(refinement.name).mappings.\(mapping.fieldName)")
                return CompiledGeneratedModelBinding(fieldName: mapping.fieldName,
                    value: .init(expression: expression, operators: lowerer.operators,
                        actionDependencies: semantics.behavior.enabledActionDependencies),
                    projected: mapping.projected, expectedType: mapping.valueType)
            }
            return .init(id: property.id, name: refinement.name,
                instanceName: instance.name, targetModelType: instance.targetModelType,
                destination: refinement.destination, behavior: refinement.behavior,
                parameters: parameters, state: state)
        }
    }

    private func compiledRefinements(
        lowerer: inout Lowerer,
        layout: DeclTable,
        semantics: CompiledSemantics
    ) throws -> [CompiledRefinement] {
        return try zip(refinements, layout.refinementProperties).map { refinement, property in
            guard let instanceOffset = moduleInstances.firstIndex(where: refinement.instance.resolves) else {
                throw CompilationDiagnostic(
                    code: .unresolvedRefinementInstance,
                    stage: .linking,
                    path: "refinements.\(refinement.name).instance",
                    expected: "a directly declared module instance",
                    actual: "no matching instance",
                    nextSafeAction: "Declare the referenced Instance in this specification, then compile again."
                )
            }
            let instance = moduleInstances[instanceOffset]
            guard let instanceID = layout.moduleInstanceID(named: instance.name) else {
                throw CompilationDiagnostic(
                    code: .unresolvedRefinementInstance,
                    stage: .linking,
                    path: "refinements.\(refinement.name).instance",
                    expected: "the compiled instance identity",
                    actual: "no compiled instance identity",
                    nextSafeAction: "Compile the source model again."
                )
            }
            let abstractModule = try instance.module.loweredSourceModel()
            let mappings = Dictionary(uniqueKeysWithValues: refinement.mappings.map { ($0.target, $0.source) })
            let modelParametersByBinder = Dictionary(uniqueKeysWithValues: layout.parameters.map {
                ($0.binder, $0.reference)
            })
            var modelParameterDependencies: Set<ParameterReference> = []
            let parameters = Dictionary(uniqueKeysWithValues: try abstractModule.formalParameters.map { parameter in
                guard let source = mappings[parameter.name] else {
                    throw CompilationDiagnostic(
                        code: .incompleteRefinementMapping,
                        stage: .binding,
                        path: "refinements.\(refinement.name).mappings.\(parameter.name)",
                        expected: "an explicit mapping",
                        actual: "no mapping",
                        nextSafeAction: "Map every abstract declaration, then compile again."
                    )
                }
                let compiled = try lowerer.refinementExpression(
                    source,
                    at: "refinements.\(refinement.name).mappings.\(parameter.name)"
                )
                var pending = [compiled]
                while let expression = pending.popLast() {
                    if case .boundValue(let binder) = expression.operation,
                       let reference = modelParametersByBinder[binder] {
                        modelParameterDependencies.insert(reference)
                    }
                    pending.append(contentsOf: expression.children)
                }
                let dependencies = compiled.stateRequirements(operators: lowerer.operators)
                guard dependencies.variables.isEmpty && dependencies.requiresCompleteState == false else {
                    throw CompilationDiagnostic(
                        code: .stateDependentRefinementParameter,
                        stage: .binding,
                        path: "refinements.\(refinement.name).mappings.\(parameter.name)",
                        expected: "a state-independent module parameter",
                        actual: "a mapping that reads concrete state",
                        nextSafeAction: "Use a constant mapping for the abstract module parameter."
                    )
                }
                return (parameter.name, source)
            })
            var specialized = abstractModule.specializing(parameters: parameters)
            let parameterDependencies = parameters.values.reduce(into: Set<String>()) {
                $0.formUnion($1.freeVariableNames)
            }
            specialized.formalParameters += formalParameters.filter {
                parameterDependencies.contains($0.name)
                    && !specialized.formalParameters.contains($0)
            }
            specialized.parameters += self.parameters.filter { modelParameterDependencies.contains($0.reference) }
            // A TLC exploration constraint is configuration, not part of C!Spec.
            specialized.constraints = []
            specialized.actionConstraints = []
            return .init(
                id: property.id,
                name: refinement.name,
                instance: instanceID,
                operator: refinement.operator,
                abstract: try specialized.compile(),
                variableMappings: try abstractModule.variables.map { variable in
                    guard let source = mappings[variable.name] else {
                        throw CompilationDiagnostic(
                            code: .incompleteRefinementMapping,
                            stage: .binding,
                            path: "refinements.\(refinement.name).mappings.\(variable.name)",
                            expected: "an explicit mapping",
                            actual: "no mapping",
                            nextSafeAction: "Map every abstract declaration, then compile again."
                        )
                    }
                    let expression = try lowerer.refinementExpression(
                        source,
                        at: "refinements.\(refinement.name).mappings.\(variable.name)"
                    )
                    return .init(expression: expression, operators: lowerer.operators,
                        actionDependencies: semantics.behavior.enabledActionDependencies)
                }
            )
        }
    }

    /// This specification with each closed initial value replaced by the literal it folded to. The identity names
    /// the folded specification, the same one a literal initial value gives.
    private func folding(_ values: [String: TLAValue]) -> TLASpec {
        guard !values.isEmpty else { return self }
        var folded = self
        folded.variables = variables.map { variable in
            guard case .closed = variable.initialization, let value = values[variable.name] else { return variable }
            return NamedVar(name: variable.name, initialization: .value(value), tlaName: variable.tlaName,
                displayLabel: variable.displayLabel, generatedSwiftType: variable.generatedSwiftType,
                resolvedValueType: variable.resolvedValueType,
                authoredSwiftType: variable.authoredSwiftType, origin: variable.origin, isControl: variable.isControl)
        }
        return folded
    }

    var compilationIdentity: CompilationIdentity {
        var encoder = CanonicalSpecificationEncoder()
        let source = encoder.encode(self)
        let value = SHA256.hash(data: Data(source.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return .init(value: value)
    }
}

func directActionCalls(
    _ actions: [CompiledAction],
    emittedActionNames: [ActionID: String]
) throws -> [(call: CompiledActionCall, renderedName: String)] {
    var calls: [(call: CompiledActionCall, renderedName: String)] = []
    for action in actions where action.bindings.allSatisfy({ $0.literalMembers != nil }) {
        guard let emittedName = emittedActionNames[action.id] else {
            throw CompilationDiagnostic(
                code: .compilationIdentityMismatch,
                stage: .rendering,
                path: "actions[\(action.id.ordinal)]",
                expected: "a rendered action name",
                actual: "no rendered name",
                nextSafeAction: "Compile the source model again."
            )
        }
        let domains = action.bindings.compactMap(\.literalMembers)
        func addCalls(_ position: Int, arguments: [CompiledValue], indices: [Int]) {
            guard position < action.bindings.count else {
                let suffix = indices.isEmpty ? "" : "__\(indices.map(String.init).joined(separator: "_"))"
                calls.append((
                    call: .init(action: action.id, arguments: arguments),
                    renderedName: "\(emittedName)\(suffix)"
                ))
                return
            }
            for (index, value) in domains[position].enumerated() {
                addCalls(position + 1, arguments: arguments + [value], indices: indices + [index])
            }
        }
        addCalls(0, arguments: [], indices: [])
    }
    return calls
}
