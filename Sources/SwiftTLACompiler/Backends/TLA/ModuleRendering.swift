import Foundation
import Crypto
import SwiftTLA

extension IRProgram {
    package func renderAuthoredPlusCal(
        declarations rendered: RenderedModule, fairnessProfile: CompiledFairnessProfile? = nil
    ) throws -> TLAModuleSource? {
        guard let authoredAlgorithm else { return nil }
        // PlusCal's translated program and declarations use mathematical integers.
        let declarations = try rendered.source.declaresConfiguredInt64
            ? renderModule(named: moduleName, owningRoot: moduleName, structuralPath: [], reserving: [],
                allowConfiguredIntegers: false)
            : rendered
        for function in functions {
            var pending = [function.body] + (function.domainGuard.map { [$0] } ?? [])
            while let expression = pending.popLast() {
                if case .enabledAction = expression.operation {
                    throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .rendering,
                        path: "export.plusCal.helpers", expected: "a helper independent of translated action names",
                        actual: "a helper queries action enabledness",
                        nextSafeAction: "Resolve enabledness against the authored PlusCal translation before exporting this helper.")
                }
                pending.append(contentsOf: expression.children)
            }
        }
        var metadata = moduleMetadata
        metadata.modelValueNames = exportedModelValueNames
        var renderer = TLAEmitter(moduleName: declarations.moduleName,
            reservedNames: metadata.modelValueNames.union(metadata.modelValueSymbols.values).union(metadata.constants.map(\.name)),
            layout: layout, bindings: .init(binders: binderNames), operators: .init(),
            actions: behavior.actions, functions: functions, enums: enums, moduleNames: declarations.moduleNames,
            parameterDomains: behavior.parameterDomains, modelValueSymbols: metadata.modelValueSymbols)
        // The declarations were rendered with these names; the helpers and the algorithm must call the same ones.
        let exported = exportedFunctions
        renderer.functionNames = exported.names
        renderer.functionsWithoutDefinition = exported.withoutDefinition
        let defineSection = try stateReadingFunctionOrder()
        renderer.functionsReadingStateByName = Set(defineSection)
        renderer.operatorParameters = operatorParameters
        renderer.localDefinitions = try localDefinitionPlacement(exported)
        let constants = metadata.constants.sorted { $0.name < $1.name }.map {
            "ASSUME \($0.name) = \(RenderedSpecification.renamingModelValues($0.value, names: metadata.modelValueSymbols))"
        }
        // An instance called by name is declared before the definitions that call it.
        let instances = try instancesCalledByName(exported).map(renderer.importedInstance)
        let prelude = try constants + instances.map(\.text) + renderer.resolvedFunctionDefinitions(excluding: Set(defineSection))
            + formalModuleReplacements.map(renderer.formalModuleReplacement) + renderer.assumptions(behavior)
        let define = try defineSection.filter {
            !exported.withoutDefinition.contains($0) && renderer.localDefinitions.captures[$0] == nil
        }.map(renderer.resolvedFunctionDefinition)
        let selectedAlgorithm = fairnessProfile.map { authoredAlgorithm.selecting($0, layout: layout) }
            ?? authoredAlgorithm
        let views = try behavior.validationViews.map { "__SwiftTLAView\($0.index) == \(try renderer.state($0.expression))" }
        let typeInvariant = try typeOK(configuredIntegers: false)
        let postconditions = try behavior.validationPostconditions.map {
            "\($0.name) == \(try renderer.state($0.expression))"
        }
        let initialSelection = try plusCalInitialSelectionNames.map { names in
            guard let selected = declarations.selectedInitialPredicates else {
                throw PlusCalTranslationSection.invalidInitialSelection()
            }
            var predicates = declarations.ordinaryInitialPredicates
            if let index = layout.variables.firstIndex(where: { $0.declaration.origin == .programCounter }) {
                predicates[index] = try .text(authoredAlgorithm.initialControl(for: layout.variables[index].id, renderer: renderer))
            }
            return PlusCalTranslationSection.InitialSelection(names: names, specification: layout.specificationName,
                ordinaryPredicates: predicates, selectedPredicates: selected)
        }
        let module = try metadata.authoredPlusCalModule(algorithm: selectedAlgorithm,
            layout: layout, declarations: declarations,
            prelude: prelude, define: define,
            postTranslation: declarations.instances.map(\.text) + views + postconditions + (typeInvariant.map { [$0.definition] } ?? []),
            parameterNames: layout.parameters.map { binderNames[$0.binder]! },
            requiredModules: requiredStandardModules.union(typeInvariant?.modules ?? []), fairnessProfile: fairnessProfile,
            initialSelection: initialSelection)
        return try PlusCalEmitter(module: module, formalRenderer: renderer).render()
    }

    var plusCalInitialSelectionNames: PlusCalInitialSelectionNames? {
        guard authoredAlgorithm != nil, behavior.initialInvariant != nil else { return nil }
        let reserved = occupiedNames.union(exportedFunctions.names.values)
        func available(_ prefix: String) -> String {
            var name = prefix
            while reserved.contains(name) { name += "_" }
            return name
        }
        return .init(initial: available("__SwiftTLASelectedInit"), specification: available("__SwiftTLASelectedSpec"))
    }

    package func renderModule() throws -> RenderedModule {
        try renderModule(globalFreeze: nil)
    }

    func renderModule(globalFreeze: GlobalFreeze?) throws -> RenderedModule {
        // A module of definitions alone gives TLC nothing to check; it reaches TLA+ as an import of a model.
        guard !layout.variables.isEmpty || !behavior.actions.isEmpty || !behavior.invariants.isEmpty
                || !behavior.reachabilityProperties.isEmpty || !behavior.temporalProperties.isEmpty
                || behavior.assume != nil || authoredAlgorithm != nil else {
            throw CompilationDiagnostic(code: .rootWithoutBehavior, stage: .rendering,
                path: "export.\(moduleName)", expected: "a model with state, actions, properties or assumptions",
                actual: "a module that declares only definitions",
                nextSafeAction: "Export the model that imports this module; its definitions are written where the model uses them.")
        }
        return try renderModule(named: moduleName, owningRoot: moduleName, structuralPath: [], reserving: [],
            globalFreeze: globalFreeze)
    }

    package func renderGeneratedModelValue(_ value: CompiledStateQuery) throws -> String {
        try generatedModelOperand(value).description
    }

    func generatedModelOperand(_ value: CompiledStateQuery) throws -> TLAExpressionSource {
        // A mapping is written into the module that renderModule produced, so it calls the same function names.
        try expressionRenderer(exportedFunctions).stateSource(value.expression)
    }

    /// A renderer for one expression of this program, without the options of a whole module.
    private func expressionRenderer(_ exported: ExportedFunctions) -> TLAEmitter {
        let moduleNames = moduleImports.names(for: moduleMetadata.imports,
            rootName: moduleName, namespace: false, configured: !formalModuleReplacements.isEmpty, reserving: [])
        var renderer = TLAEmitter(moduleName: moduleNames[moduleMetadata.name]!,
            reservedNames: exportedModelValueNames.union(moduleMetadata.modelValueSymbols.values).union(moduleMetadata.constants.map(\.name)),
            layout: layout, bindings: .init(binders: binderNames), operators: .init(),
            actions: behavior.actions, functions: functions, enums: enums, moduleNames: moduleNames,
            parameterDomains: behavior.parameterDomains, modelValueSymbols: moduleMetadata.modelValueSymbols)
        renderer.functionNames = exported.names
        renderer.functionsWithoutDefinition = exported.withoutDefinition
        renderer.functionsReadingStateByName = functionsReadingStateByName
        renderer.operatorParameters = operatorParameters
        return renderer
    }

    /// The names that the module declares at its top level before any resolved function is named.
    var declaredNames: Set<String> {
        var reserved = Set(layout.declarations.filter { $0.kind != .variable }.map(\.name))
            .union(layout.variables.map(\.formalName)).union(layout.properties.map(\.formalName))
        reserved.formUnion(moduleMetadata.constants.map(\.name))
        reserved.formUnion(layout.parameters.map { $0.reference.name })
        reserved.formUnion(typeParameters)
        reserved.formUnion(layout.moduleInstances.map(\.namespace))
        reserved.formUnion(refinements.map(\.name))
        reserved.formUnion(generatedRefinements.map(\.name))
        reserved.formUnion(generatedRefinements.map(\.instanceName))
        reserved.formUnion(["Init", "Next", "Spec", "vars", "StateConstraint", "ActionConstraint", "Terminating"])
        return reserved
    }

    /// Every name that the export declares or binds, apart from the names of resolved functions.
    /// A local operator's name was unique only in its LET; as a top-level definition it must meet none of these.
    /// Names that the export generates start with an underscore, which a function name never does.
    private var occupiedNames: Set<String> {
        let modules = moduleImports.names(for: moduleMetadata.imports, rootName: moduleName, namespace: false,
            configured: !formalModuleReplacements.isEmpty, reserving: [])
        return declaredNames.union(binderNames.values).union(layout.actions.map(\.renderedName))
            .union(exportedModelValueNames).union(moduleMetadata.modelValueSymbols.values)
            .union(behavior.fairnessProfiles.map(\.operatorName))
            .union(moduleMetadata.symmetrySets.map { "Symm\($0.variableName)" })
            .union(behavior.validationPostconditions.map(\.name))
            .union(modules.values).union([moduleName, layout.specificationName])
    }

    /// How the export writes the resolved functions.
    struct ExportedFunctions {
        /// The author's name of a function. A function without an entry has a generated name.
        var names: [ResolvedFunctionID: String] = [:]
        /// Instances that are called under the shared name and have no definition of their own.
        var withoutDefinition: Set<ResolvedFunctionID> = []
    }

    /// The exported name of each function, decided once for every module rendered from this program.
    ///
    /// Several functions with one author's name (instances of one definition, or of local operators that
    /// have the same name) are written as one definition under that name when the text of every one is the
    /// same. All such names are merged at once, so that functions which call each other compare equal; a name
    /// whose functions differ is taken out and the rest is compared again. The text is rendered without the
    /// options that differ between the root module, the PlusCal module and a refinement mapping. Those
    /// options do not change a value, so functions that are equal here define the same operator in each of
    /// those modules. Functions that share a name and differ in text keep a generated name each.
    var exportedFunctions: ExportedFunctions {
        var result = importedFunctionsByName
        if let plan = operatorParameters {
            // An enclosed local is written in its owner's LET, under its local name where no top-level name has it.
            let others = { (names: [ResolvedFunctionID: String]) in names.filter { plan.owners[$0.key] == nil }.values }
            let taken = occupiedNames.union(others(authoredFunctionNames)).union(others(localFunctionNames))
                .union(others(specializedFunctionNames))
            for (id, name) in plan.localNames {
                var candidate = name
                while taken.contains(candidate) { candidate += "_" }
                result.names[id] = candidate
            }
        }
        var instances: [String: [ResolvedFunctionID]] = [:]
        for (id, name) in authoredFunctionNames { instances[name, default: []].append(id) }
        if !localFunctionNames.isEmpty {
            let occupied = occupiedNames
            for (id, name) in localFunctionNames where !occupied.contains(name) {
                instances[name, default: []].append(id)
            }
        }
        for (name, ids) in instances where ids.count == 1 { result.names[ids[0]] = name }
        var merged = instances.filter { $0.value.count > 1 }.mapValues { $0.sorted { $0.ordinal < $1.ordinal } }
        while !merged.isEmpty {
            var candidate = result
            for (name, ids) in merged {
                for id in ids { candidate.names[id] = name }
            }
            let renderer = expressionRenderer(candidate)
            let differing = merged.filter { _, ids in
                // An instance that cannot be rendered here keeps its own definition.
                guard let texts = try? ids.map(renderer.resolvedFunctionDefinition) else { return true }
                return Set(texts).count != 1
            }
            guard !differing.isEmpty else {
                result = candidate
                for ids in merged.values { result.withoutDefinition.formUnion(ids.dropFirst()) }
                break
            }
            for name in differing.keys { merged[name] = nil }
        }
        // Copies of one imported operator with operator parameters differ only in their callbacks, which the export
        // writes at each call; copies with the same text are one definition.
        var aliases: [ResolvedFunctionID: ResolvedFunctionID] = [:]
        if let plan = operatorParameters {
            let copies = Dictionary(grouping: specializedFunctionNames.filter {
                plan.signatures[$0.key] != nil && result.names[$0.key] == nil
            }, by: \.value).mapValues { $0.map(\.key).sorted { $0.ordinal < $1.ordinal } }.filter { $0.value.count > 1 }
            if !copies.isEmpty {
                var candidate = result
                for (name, ids) in copies { for id in ids { candidate.names[id] = name } }
                let renderer = expressionRenderer(candidate)
                for ids in copies.values {
                    guard let texts = try? ids.map(renderer.resolvedFunctionDefinition), Set(texts).count == 1 else { continue }
                    for id in ids.dropFirst() {
                        aliases[id] = ids[0]
                        result.withoutDefinition.insert(id)
                    }
                }
            }
        }
        // Instances of one name whose texts differ keep the author's name with a numeric suffix, in resolution order;
        // so does each copy of an imported operator that is not called by its own name.
        var separate = instances.filter { _, ids in ids.contains { result.names[$0] == nil } }
        for (id, name) in specializedFunctionNames where result.names[id] == nil && aliases[id] == nil {
            separate[name, default: []].append(id)
        }
        if !separate.isEmpty {
            // An author's own name is declared; every other name in the module stays taken.
            var taken = occupiedNames.subtracting(instances.keys.filter { separate[$0] != nil })
                .union(result.names.values)
                .union(instances.keys.filter { separate[$0] == nil })
                .union(layout.controlLocations.map(\.formalName)).union(layout.procedures.map(\.name))
            for (name, ids) in separate.sorted(by: { $0.key < $1.key }) {
                var suffix = 0
                for id in ids.sorted(by: { $0.ordinal < $1.ordinal }) where result.names[id] == nil {
                    var candidate = suffix == 0 ? name : "\(name)_\(suffix)"
                    while taken.contains(candidate) || moduleImports.module(declaring: candidate) != nil {
                        suffix += 1
                        candidate = "\(name)_\(suffix)"
                    }
                    result.names[id] = candidate
                    taken.insert(candidate)
                    suffix += 1
                }
            }
        }
        for (copy, first) in aliases { result.names[copy] = result.names[first] }
        return result
    }

    /// The typed copies of imported operators that the export replaces by a call to the operator by name.
    ///
    /// The root module calls `Name(...)` (an operator of a module it extends) or `Instance!Name(...)` instead of
    /// its own copy when the copy's definition line, rendered with every such copy under its imported name, is
    /// the same text as the imported operator's linked definition: the module's own text with the instance's
    /// substitutions applied. TLC then evaluates the module's text, which is the same expression. A copy whose
    /// text differs (a typed choice, a value the type checker specialised, a call that keeps a generated name)
    /// stays a definition of the root; the comparison is repeated without it until nothing changes, so that
    /// copies which call each other are replaced only together. Not replaced: copies with a capture or a
    /// callback, copies that take the state as parameters, operators of a configured module or of a module
    /// with a CommunityModules name, and instances with a substitution that calls a definition or binds a
    /// name. In a model with a PlusCal algorithm both modules write the same calls; the PlusCal module writes
    /// the INSTANCE lines in its prelude, before the algorithm declares the variables, so there an instance
    /// whose substitution reads a state variable, or whose name the PlusCal translator declares, keeps copies.
    var importedFunctionsByName: ExportedFunctions {
        guard !importedFunctionDefinitions.isEmpty else { return .init() }
        let readingByName = functionsReadingStateByName
        let translatorNames = plusCalTranslatorNames
        var candidates = importedFunctionDefinitions.filter { id, definition in
            (definition.instance.map { instance in
                guard let imported = importedInstances[instance] else { return false }
                return authoredAlgorithm == nil
                    || (!imported.readsState && !translatorNames.contains(imported.formalName))
            } ?? true)
                && (readingByName.contains(id) || !readsState(id))
        }
        while !candidates.isEmpty {
            var exported = ExportedFunctions()
            for (id, definition) in candidates {
                exported.names[id] = definition.name
                exported.withoutDefinition.insert(id)
            }
            let renderer = expressionRenderer(exported)
            let differing = candidates.filter { id, definition in
                (try? renderer.resolvedFunctionDefinition(id)) != definition.text
            }
            guard !differing.isEmpty else { return exported }
            for id in differing.keys { candidates[id] = nil }
        }
        return .init()
    }

    /// The names that the PlusCal translator declares beside the model's definitions.
    private var plusCalTranslatorNames: Set<String> {
        guard let authoredAlgorithm else { return [] }
        return Set(["pc", "stack", "self", "ProcSet", "Init", "Next", "Spec", "vars", "Termination",
            "defaultInitValue", "Done", "Error", authoredAlgorithm.name]
            + authoredAlgorithm.processes.map(\.name) + layout.controlLocations.map(\.formalName)
            + layout.procedures.map(\.name) + layout.variables.map(\.formalName))
    }

    /// The named instances that the export calls by name, in declaration order.
    func instancesCalledByName(_ exported: ExportedFunctions) -> [ImportedInstance] {
        // A copy written under its own (suffixed) name calls nothing by name; only the operator's own name does.
        let used = Set(exported.names.compactMap { id, name -> ModuleInstanceID? in
            guard let definition = importedFunctionDefinitions[id], definition.name == name else { return nil }
            return definition.instance
        })
        return layout.moduleInstances.filter { used.contains($0.id) }.compactMap { importedInstances[$0.id] }
    }

    /// The functions whose exported definition reads the state variables by name, as the author wrote it.
    ///
    /// A function keeps the state it reads as explicit parameters when a call to it can be written against
    /// substituted state: the initial-state failure predicates name the candidate value of each earlier
    /// variable, in every initializer and in the invariant selected for the initial states. The PlusCal
    /// module declares its definitions before the algorithm's variables, so in a model with an algorithm only
    /// the functions in its `define` section can read state by name.
    var functionsReadingStateByName: Set<ResolvedFunctionID> {
        do {
            return Set(try stateReadingFunctionOrder())
        } catch {
            preconditionFailure("A closure search over the call graph failed on a numbered graph: \(error)")
        }
    }

    /// In an authored algorithm this is the ordered `define` section. Its functions are nonrecursive,
    /// are unreachable from functions outside the section, and are not called with substituted initial state.
    private func stateReadingFunctionOrder() throws -> [ResolvedFunctionID] {
        var roots = behavior.initializations.map { initialization -> IRExpr in
            switch initialization.initialization {
            case .value(let expression), .memberOf(let expression): expression
            }
        }
        if let selected = behavior.initialInvariant {
            roots += behavior.invariants.filter { $0.id == selected }.map(\.predicate.expression)
        }
        // The export graph numbers functions from one and visits direct callees in ordinal order.
        let callees = functions.map { $0.callees.map { $0.ordinal + 1 }.sorted() }
        let substituted = try ExportGraph.reached(successors: callees,
            from: ResolvedFunction.calledFunctions(in: roots).map { $0.ordinal + 1 })
        let candidates = functions.indices.filter { !substituted[$0] }
        if authoredAlgorithm == nil {
            return candidates.map(ResolvedFunctionID.init(ordinal:))
        }
        let defined = Set(candidates.filter { plusCalDefineFunctions.contains(.init(ordinal: $0)) }.map { $0 + 1 })
        return try ExportGraph.defineSection(callees: callees, defined: defined)
            .map { ResolvedFunctionID(ordinal: $0 - 1) }
    }

    var exportedModelValueNames: Set<String> {
        refinements.reduce(moduleMetadata.modelValueNames.union(CompiledValue.modelValueNames(
            in: moduleMetadata.constants.map { CompiledValue(formal: $0.value) }))) {
            $0.union($1.abstract.exportedModelValueNames)
        }
    }

    private func renderModule(
        named name: String, owningRoot: String, structuralPath: [String],
        reserving reservedModuleNames: Set<String>, allowConfiguredIntegers: Bool = true, globalFreeze: GlobalFreeze? = nil
    ) throws -> RenderedModule {
        guard moduleMetadata.formalParameters.isEmpty else {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .rendering,
                path: "export.\(moduleMetadata.name)", expected: "a resolved standalone module",
                actual: "formal parameters need resolved module bindings",
                nextSafeAction: "Resolve the complete module closure before typed export.")
        }
        var metadata = moduleMetadata
        let exported = exportedFunctions
        let calledInstances = instancesCalledByName(exported)
        // A module reached through a named instance is in the bundle only when the root calls it by name.
        var directImports = metadata.imports
        for instance in calledInstances where !directImports.contains(instance.module) {
            directImports.append(instance.module)
        }
        let moduleNames = moduleImports.names(for: directImports,
            rootName: name, namespace: !structuralPath.isEmpty, configured: !formalModuleReplacements.isEmpty,
            reserving: reservedModuleNames)
        metadata.name = moduleNames[moduleMetadata.name]!
        metadata.typeParameters = typeParameters
        let renderedName = metadata.name
        let renderedOwner = structuralPath.isEmpty ? renderedName : owningRoot
        var replacements = formalModuleReplacements.map { $0.configuration(moduleNames: moduleNames) }
            + moduleImports.replacements(for: metadata.imports, moduleNames: moduleNames)
        let modelValues = exportedModelValueNames
        var reserved = declaredNames
        for value in modelValues.subtracting(metadata.modelValueNames).sorted() where reserved.contains(value) {
            guard metadata.constants.contains(where: { $0.name == value && $0.value == .constant(value) }) else {
                throw CompilationDiagnostic(code: .invalidFormalDeclaration, stage: .rendering,
                    path: "export.\(name).modelValues", expected: "a model value distinct from module declarations",
                    actual: "imported model value '\(value)' conflicts with a declared symbol",
                    nextSafeAction: "Rename the model value or the conflicting declaration.")
            }
        }
        metadata.modelValueNames = modelValues
        // Generated operators and their locals must not take a name that a resolved function now carries.
        reserved.formUnion(exported.names.values)
        var renderer = TLAEmitter(moduleName: renderedName,
            reservedNames: metadata.modelValueNames.union(metadata.modelValueSymbols.values).union(metadata.constants.map(\.name)),
            layout: layout, bindings: .init(binders: binderNames), operators: .init(),
            actions: behavior.actions, functions: functions, enums: enums, moduleNames: moduleNames,
            parameterDomains: behavior.parameterDomains, modelValueSymbols: metadata.modelValueSymbols,
            // A by-name operand can be evaluated fewer times by record-set membership.
            groupTotalRecordFields: structuralPath.isEmpty && directImports.isEmpty && refinements.isEmpty
                && formalModuleReplacements.isEmpty && metadata.symmetrySets.isEmpty
                && requiredStandardModules.union(metadata.extendsModules).isSubset(of: [.integers, .naturals, .finiteSets, .sequences]))
        renderer.functionNames = exported.names
        renderer.functionsWithoutDefinition = exported.withoutDefinition
        renderer.functionsReadingStateByName = functionsReadingStateByName
        renderer.operatorParameters = operatorParameters
        renderer.localDefinitions = try localDefinitionPlacement(exported)
        // A generated refinement's mappings are written into this module after it is rendered
        // (`renderGeneratedModelValue`), so a fold there calls this module's FoldRight.
        if generatedRefinements.contains(where: { ($0.parameters + $0.state).contains { $0.value.expression.containsFold } }) {
            renderer.declareFoldRight()
        }
        if structuralPath.isEmpty, allowConfiguredIntegers, let arithmetic = configuredInt64Arithmetic {
            let occupied = reserved.union(binderNames.values).union(modelValues)
                .union(layout.actions.map(\.renderedName)).union(moduleNames.values)
            var prefix = "__\(renderedName)_Int64"
            while occupied.contains(where: { $0.hasPrefix(prefix) }) { prefix += "_" }
            renderer.configuredInt64 = ConfiguredInt64(prefix: prefix, extendedArithmetic: arithmetic)
        }
        try renderer.install(expressionOutlining, reserving: reserved.union(modelValues)
            .union(metadata.modelValueSymbols.values).union(binderNames.values)
            .union(layout.actions.map(\.renderedName)).union(moduleNames.values))
        if directImports.isEmpty && formalModuleReplacements.isEmpty && renderer.configuredInt64 == nil {
            renderer.shapeOperators = ShapeOperators(reserving: reserved.union(modelValues)
                .union(metadata.modelValueSymbols.values).union(binderNames.values)
                .union(layout.actions.map(\.renderedName)).union(moduleNames.values))
        }
        var imports: [TLAModuleFile] = []
        var ownership: [TLAModuleBundle.OwnershipEntry] = []
        var dependencies: [TLAModuleBundle.ModuleDependency] = []
        var instances: [TLAModuleSource.Section] = []
        var renderedRefinements: [String] = []
        var nestedModuleNames = Set(moduleImports.modules.map { $0.metadata.name })
            .union(moduleNames.values).union(reservedModuleNames)
        for refinement in refinements {
            guard let instance = layout.moduleInstances.first(where: { $0.id == refinement.instance }) else {
                throw CompilationDiagnostic(code: .unresolvedRefinementInstance, stage: .rendering,
                    path: "export.\(name).refinements.\(refinement.name)", expected: "a resolved module-instance identity",
                    actual: "missing instance", nextSafeAction: "Resolve the refinement instance before typed export.")
            }
            guard refinement.operator == .spec else {
                throw CompilationDiagnostic(code: .unsupportedRefinementTarget, stage: .rendering,
                    path: "export.\(name).refinements.\(refinement.name)", expected: "a resolved specification target",
                    actual: "\(refinement.operator)", nextSafeAction: "Resolve the target behavior before typed export.")
            }
            // The abstract module is written from its typed program, which holds only what its behaviour uses.
            // A module without a behaviour has no `Spec` there, so `Instance!Spec` would name nothing.
            guard !refinement.abstract.layout.variables.isEmpty || !refinement.abstract.behavior.actions.isEmpty else {
                throw CompilationDiagnostic(code: .unsupportedRefinementTarget, stage: .rendering,
                    path: "export.\(name).refinements.\(refinement.name)", expected: "an abstract module with a behaviour",
                    actual: "the abstract module declares no variables or actions",
                    nextSafeAction: "Refine a module that declares its state and actions, or check the formula as a property.")
            }
            let importedName = "\(renderedName)__Refinement\(instance.id.ordinal)"
            let path = structuralPath + [instance.namespace]
            let abstract = try refinement.abstract.renderModule(named: importedName, owningRoot: renderedOwner,
                structuralPath: path, reserving: nestedModuleNames)
            nestedModuleNames.insert(abstract.moduleName)
            nestedModuleNames.formUnion(abstract.imports.map(\.name))
            guard refinement.abstract.layout.variables.count == refinement.variableMappings.count else {
                throw CompilationDiagnostic(code: .incompleteRefinementMapping, stage: .rendering,
                    path: "export.\(name).refinements.\(refinement.name)", expected: "one resolved mapping per abstract variable",
                    actual: "mapping count differs", nextSafeAction: "Resolve all variable mappings before typed export.")
            }
            var mappings = try zip(refinement.abstract.layout.variables, refinement.variableMappings).map {
                try ($0.formalName, renderer.stateSource($1.expression))
            }
            for parameter in refinement.abstract.layout.parameters {
                guard let concrete = layout.parameters.first(where: { $0.reference == parameter.reference }),
                      let abstractName = refinement.abstract.binderNames[parameter.binder] else {
                    throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .rendering,
                        path: "export.\(name).refinements.\(refinement.name).parameters",
                        expected: "a concrete parameter with the same resolved identity",
                        actual: "unbound abstract parameter \(parameter.reference.name)",
                        nextSafeAction: "Map the abstract configuration to a concrete model parameter.")
                }
                mappings.append((abstractName, .reference(try renderer.binderName(concrete.binder))))
            }
            let constants = refinement.abstract.moduleMetadata.constants
            mappings += constants.map { ($0.name, .literal($0.value)) }
            mappings += refinement.abstract.exportedModelValueNames.subtracting(constants.map(\.name)).sorted()
                .map { ($0, .reference($0)) }
            let declaration = try TLAModuleSource.Section.instance(instance.formalName, of: abstract.moduleName,
                bindings: mappings)
            instances.append(declaration)
            for (offset, replacement) in abstract.moduleReplacements.enumerated() {
                let forwarded = "\(abstract.moduleName)__Configuration\(offset)"
                instances.append(try declaration.forwarding(replacement.definitionName, as: forwarded,
                    through: instance.formalName))
                replacements.append(.init(moduleName: replacement.moduleName,
                    operatorName: replacement.operatorName, definitionName: forwarded))
            }
            renderedRefinements.append("\(refinement.name) == \(instance.formalName)!Spec")
            imports.append(.init(name: abstract.moduleName, tla: abstract.renderedModuleSource))
            imports += abstract.imports
            ownership.append(.init(moduleName: abstract.moduleName, owningRoot: renderedOwner, structuralPath: path))
            ownership += abstract.importedOwnership
            dependencies.append(.init(importingModule: renderedName, importedModule: abstract.moduleName, structuralPath: path))
            dependencies += abstract.dependencies
        }
        var uniqueReplacements: [TLCModuleReplacement] = []
        for replacement in replacements {
            if let existing = uniqueReplacements.first(where: {
                $0.moduleName == replacement.moduleName && $0.operatorName == replacement.operatorName
            }) {
                guard existing == replacement else {
                    throw CompilationDiagnostic(code: .duplicateFormalModuleReplacement, stage: .rendering,
                        path: "export.\(name).configuration.\(replacement.moduleName).\(replacement.operatorName)",
                        expected: "one replacement for each exported module operator",
                        actual: "conflicting configuration definitions",
                        nextSafeAction: "Resolve each configured module instance into a distinct export scope.")
                }
            } else {
                uniqueReplacements.append(replacement)
            }
        }
        replacements = uniqueReplacements
        let instanceLines = try calledInstances.map(renderer.importedInstance)
        // The root module states the types of its state variables, just before its assumptions; a module it
        // instances does not repeat them.
        let typeInvariant = structuralPath.isEmpty ? try typeOK(configuredIntegers: renderer.configuredInt64 != nil) : nil
        let freeze = try globalFreeze.map { try globalFreezeClauses($0, renderer: renderer) }
        var result = try metadata.assembleModule(behavior: behavior, renderer: renderer,
            definitions: [], definitionsBeforeInstances: instanceLines + (typeInvariant.map { [.rendered($0.definition)] } ?? []),
            definitionsAfterInstances: [], instances: instances,
            recursiveFunctions: renderer.resolvedFunctionSections(), renderedRefinements: renderedRefinements,
            renderedFormalModuleReplacements: formalModuleReplacements.map(renderer.formalModuleReplacement),
            configuration: metadata.tlcConfiguration(specificationName: layout.specificationName, behavior: behavior, replacements: replacements,
                refinementNames: refinements.map(\.name), hasState: !layout.variables.isEmpty)
                .includingIntrinsicInvariant(typeInvariant?.name),
            requiredStandardModules: requiredStandardModules.union(typeInvariant?.modules ?? []),
            importedNames: metadata.imports.map { moduleNames[$0] ?? $0 }, instancesAfterBehavior: true, globalFreeze: freeze)
        result.moduleReplacements = replacements
        result.imports = imports
        result.importedOwnership = ownership
        result.dependencies = dependencies
        try moduleImports.append(to: &result, directImports: directImports, moduleNames: moduleNames,
            rootName: renderedName, owningRoot: renderedOwner, structuralPath: structuralPath)
        var uniqueImports: [TLAModuleFile] = []
        for imported in result.imports {
            if let existing = uniqueImports.first(where: { $0.name == imported.name }) {
                guard existing == imported else {
                    throw CompilationDiagnostic(code: .conflictingFormalModuleSource, stage: .rendering,
                        path: "export.\(name).imports.\(imported.name)",
                        expected: "one compiled source per module name", actual: "different imported module bodies",
                        nextSafeAction: "Give distinct formal modules distinct names.")
                }
            } else {
                uniqueImports.append(imported)
            }
        }
        result.imports = uniqueImports
        var owned: Set<String> = []
        result.importedOwnership = result.importedOwnership.filter { owned.insert($0.moduleName).inserted }
        return result
    }

    private func globalFreezeClauses(_ freeze: GlobalFreeze, renderer: TLAEmitter) throws -> GlobalFreezeClauses {
        let path = "export.\(moduleName).globalFreeze"
        guard !freeze.fields.isEmpty, Set(freeze.fields.map(\.formalName)).count == freeze.fields.count else {
            throw CompiledValueType.diagnostic(path, "select distinct state fields to freeze")
        }
        let key = StateExpr.freshBoundName("j", avoiding: occupiedNames)
        let goal = try renderer.stateSource(.value(.integer(freeze.goal)))
        let level = try TLAExpressionSource.reference("TLCGet").applying([.literal(.string("level"))])
        let nextLevel = level.infix(.add, .literal(.int(1)))
        let unfrozen = TLAExpressionSource.literal(.int(0))
        var clauses = GlobalFreezeClauses()
        for (index, field) in freeze.fields.enumerated() {
            guard let variable = layout.variables.first(where: {
                $0.formalName == field.formalName && $0.declaration.name == field.sourceName && $0.exposesPublicState
            }), variable.authoredSwiftType == .swiftDictionary(.swiftString, .int), variableTypes[variable.id] == .dictionary(.string, .int) else {
                throw CompiledValueType.diagnostic(path + "." + field.formalName, "expected a [String: Int] state field")
            }
            let slot = index + 2
            guard !layout.checkingRegisters.contains(where: { $0.id.ordinal == slot }) else {
                throw CompiledValueType.diagnostic(path, "checking register \(slot) is already in use")
            }
            let id = TLAExpressionSource.literal(.int(slot))
            let register = try TLAExpressionSource.reference("TLCGet").applying([id])
            let set = TLAExpressionSource.reference("TLCSet")
            let initial = try set.applying([id, unfrozen])
            clauses.initializations.append(.declaration("ASSUME \(initial)"))

            let current = TLAExpressionSource.reference(field.formalName)
            let next = TLAExpressionSource.assembled("\(current)'")
            let thresholdAllowsMove = register.equal(to: unfrozen).infix(.or, level.infix(.lessThan, register))
            clauses.filters.append(thresholdAllowsMove.infix(.or, next.equal(to: current)).parenthesized())

            let reachesGoal = try next[.reference(key)].equal(to: goal)
                .quantified(.existential, name: key, in: next.domain, spacedColon: true)
            let firstGoal = register.equal(to: unfrozen).infix(.and, reachesGoal).parenthesized()
            let update = try set.applying([id, nextLevel])
            clauses.updates.append(firstGoal.infix(.implies, update).parenthesized())
        }
        return clauses
    }
}

struct GlobalFreezeClauses {
    var initializations: [TLAModuleSource.Section] = []
    var filters: [TLAExpressionSource] = []
    var updates: [TLAExpressionSource] = []

    func appending(to body: TLAExpressionSource) -> TLAExpressionSource {
        // TLC must bind the successor and accept every frozen field before it may record a new threshold.
        .joined([body.parenthesized()] + filters + updates, by: .and)
    }
}

extension CompiledModuleMetadata {
    /// The text of an imported module. An imported module has no model of its own, so it is written from its
    /// lowered semantics as the author wrote it; the root that imports it is written from its typed program.
    func renderImportedModule(_ module: CompiledModule, moduleNames: [String: String]) throws -> RenderedModule {
        var metadata = self
        metadata.name = moduleNames[name] ?? name
        metadata.imports = imports.map { moduleNames[$0] ?? $0 }
        return try metadata.renderImportedModuleContents(module, moduleNames: moduleNames)
    }

    private func renderImportedModuleContents(_ module: CompiledModule, moduleNames: [String: String]) throws -> RenderedModule {
        let layout = module.layout
        guard layout.parameters.isEmpty else {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .lowering,
                path: "export.\(name).parameters",
                expected: "an imported module without model parameters",
                actual: "an imported module's text has no model parameter bindings",
                nextSafeAction: "Declare the parameters on the model that imports the module.")
        }
        let bindings = module.bindings
        let semantics = module.semantics
        let refinements = module.refinements
        let requiredStandardModules = module.requiredStandardModules
        let renderer = TLAEmitter(moduleName: name,
            reservedNames: modelValueNames.union(modelValueSymbols.values)
                .union(constants.map(\.name)).union(formalParameters.map(\.name)),
            layout: layout, bindings: bindings,
            operators: semantics.operators, actions: semantics.behavior.actions, functions: [], moduleNames: moduleNames,
            parameterDomains: semantics.behavior.parameterDomains, modelValueSymbols: modelValueSymbols)
        let definitionIDs = semantics.operators.formalDefinitionIDs.prefix(formalDefinitionCount)
        let definitions = try definitionIDs.map(renderer.formalDefinition)
        let formalRecursion = try renderer.formalRecursionDeclarations(definitionIDs)
        let instances = try semantics.moduleInstances.map(renderer.moduleInstance)
        let renderedRefinements = try refinements.map(renderer.refinement)
        let renderedFormalModuleReplacements = try semantics.formalModuleReplacements.map(renderer.formalModuleReplacement)
        let recursiveFunctions = try semantics.operators.recursiveFunctionIDs.prefix(recursiveFunctionCount).flatMap { id in
            let function = try renderer.recursiveFunction(id)
            return [function.declaration, function.body]
        }
        var behavior = semantics.behavior
        behavior.outlineGuards()
        return try assembleModule(behavior: behavior, renderer: renderer,
            definitions: definitions,
            definitionsBeforeInstances: (formalRecursion + module.definitionsBeforeInstances.map { definitions[$0] })
                .map(TLAModuleSource.Section.rendered),
            definitionsAfterInstances: module.definitionsAfterInstances.map { definitions[$0] },
            instances: instances, recursiveFunctions: recursiveFunctions.map(TLAModuleSource.Section.rendered),
            renderedRefinements: renderedRefinements,
            renderedFormalModuleReplacements: renderedFormalModuleReplacements,
            configuration: tlcConfiguration(specificationName: layout.specificationName, behavior: semantics.behavior,
                replacements: semantics.formalModuleReplacements.map { $0.configuration(moduleNames: moduleNames) },
                refinementNames: refinements.map(\.name), hasState: !layout.variables.isEmpty),
            requiredStandardModules: requiredStandardModules, importedNames: imports)
    }

    func assembleModule(
        behavior: CompiledBehavior, renderer: TLAEmitter,
        definitions: [String], definitionsBeforeInstances: [TLAModuleSource.Section], definitionsAfterInstances: [String],
        instances: [TLAModuleSource.Section], recursiveFunctions: [TLAModuleSource.Section], renderedRefinements: [String],
        renderedFormalModuleReplacements: [String], configuration: TLCConfiguration,
        requiredStandardModules: Set<StandardModule>, importedNames: [String], instancesAfterBehavior: Bool = false,
        globalFreeze: GlobalFreezeClauses? = nil
    ) throws -> RenderedModule {
        let layout = renderer.layout
        let functionLevels = renderer.functionLevels()
        func statePredicate(_ expression: IRExpr, negated: Bool = false) throws -> TLAExpressionSource {
            let rendered = try renderer.invariantPredicate(expression)
            let predicate = negated ? rendered.parenthesized().prefixed(.not) : rendered
            // TLC folds constant operators before registering invariants. Keep their
            // truth values unchanged while making initial-state witnesses observable.
            // A resolved function's level follows SANY: an argument it ignores does not raise the call's level.
            let requirements = expression.stateRequirements(operators: renderer.operators)
            let readsState = renderer.functions.isEmpty ? !requirements.variables.isEmpty
                : renderer.readsState(expression, functionLevels: functionLevels)
            guard !readsState, !requirements.requiresCompleteState,
                  let variable = layout.variables.first else { return predicate }
            let state = try renderer.stateSource(.stateVariable(variable.id))
            return predicate.parenthesized().infix(.and, state.infix(.equal, state).parenthesized())
        }
        typealias Section = TLAModuleSource.Section
        let invariants = try behavior.invariants.map {
            ($0.id, try Section.definition($0.name, body: statePredicate($0.predicate.expression)))
        } + behavior.reachabilityProperties.map {
            ($0.id, try Section.definition($0.name, body: statePredicate($0.predicate.expression, negated: true)))
        }
        let temporalProperties = try behavior.temporalProperties.map {
            ($0.id, try Section.definition($0.name, body: renderer.temporalSource($0)))
        }
        let constraint = try behavior.constraint.map {
            try Section.definition("StateConstraint", body: renderer.stateSource($0.expression))
        }
        let actionConstraint = try behavior.actionConstraint.map {
            try Section.definition("ActionConstraint", body: renderer.stateSource($0.expression))
        }
        let emittedActionNamesByID = Dictionary(
            uniqueKeysWithValues: layout.actions.map { ($0.id, $0.renderedName) }
        )
        let emittedActionCalls = try directActionCalls(
            behavior.actions,
            emittedActionNames: emittedActionNamesByID
        )
        let emittedActionCallNames = Dictionary(
            uniqueKeysWithValues: emittedActionCalls.map { ($0.call, $0.renderedName) }
        )
        let callsByAction = Dictionary(grouping: emittedActionCalls, by: { $0.call.action })
        let directModuleActions: [DirectModuleAction] = try layout.actions.enumerated().map { index, declaration in
            let compiled = behavior.actions[index]
            guard let renderedName = emittedActionNamesByID[compiled.id] else {
                throw CompilationDiagnostic(
                    code: .compilationIdentityMismatch,
                    stage: .rendering,
                    path: "actions[\(compiled.id.ordinal)]",
                    expected: "a rendered action name",
                    actual: "the compiled action identity is outside the compiled layout",
                    nextSafeAction: "Compile the source model again."
                )
            }
            var renderer = renderer
            let guardDefinitions = try renderer.outlineGuards(for: compiled)
            let body = try renderer.actionSource(compiled.body)
            let renderedBody = globalFreeze?.appending(to: body) ?? body
            return DirectModuleAction(
                guardDefinitions: guardDefinitions,
                sourceName: declaration.declaration.name,
                renderedName: renderedName,
                renderedParameters: try compiled.bindings.map { try renderer.binderName($0.binder) },
                renderedBody: renderedBody,
                calls: try callsByAction[compiled.id, default: []].map { emitted in
                    RenderedAction(
                        sourceName: declaration.declaration.name,
                        emittedBaseName: declaration.renderedName,
                        arguments: try emitted.call.arguments.map { try $0.rendered(using: layout) },
                        renderedName: emitted.renderedName
                    )
                },
                symbolicInvocation: compiled.bindings.contains { $0.literalMembers == nil }
                    ? try renderer.actionReferenceSource(compiled.id) : nil
            )
        }
        let directOutput = try renderedDirectModuleSource(
            definitionsBeforeInstances: definitionsBeforeInstances + (globalFreeze?.initializations ?? []),
            definitionsAfterInstances: definitionsAfterInstances,
            renderedInstances: instances,
            recursiveFunctions: recursiveFunctions,
            renderedInvariants: invariants.map(\.1),
            renderedTemporalProperties: temporalProperties.map(\.1),
            renderedConstraint: constraint,
            renderedActionConstraint: actionConstraint,
            renderedActions: directModuleActions,
            emittedActionCallNames: emittedActionCallNames,
            renderedRefinements: renderedRefinements,
            renderedFormalModuleReplacements: renderedFormalModuleReplacements,
            renderer: renderer,
            layout: layout,
            behavior: behavior,
            requiredStandardModules: requiredStandardModules.union(globalFreeze == nil ? [] : [.tlc, .naturals]),
            importedNames: importedNames,
            instancesAfterBehavior: instancesAfterBehavior
        )
        let renderedConfiguration = configuration.includingIntrinsicInvariant(directOutput.evaluationInvariant)
        return RenderedModule(
            moduleName: name, moduleNames: renderer.moduleNames,
            source: directOutput.source, constantValues: constants,
            localDefinitions: (renderer.foldRightDefinition().map { [$0] } ?? []) + renderer.outlineDefinitions
                + (renderer.shapeOperators?.definitions ?? []) + renderer.checkedCallDeclarations(),
            evaluationFailureDeclarations: directOutput.evaluationFailureDeclarations,
            initialEvaluationFailure: directOutput.initialFailureAggregate,
            initialEvaluationFailureRecord: directOutput.initialFailureRecord,
            configuration: renderedConfiguration,
            renderedActions: directModuleActions.filter { !$0.sourceName.isEmpty }.flatMap(\.calls),
            symbolicActions: behavior.actions.filter { $0.bindings.contains { $0.literalMembers == nil } }.map(\.id),
            definitions: definitions, instances: instances, refinements: renderedRefinements,
            properties: Dictionary(uniqueKeysWithValues: (invariants + temporalProperties).map { ($0.0, $0.1.text) }),
            constraint: constraint?.text, actionConstraint: actionConstraint?.text,
            ordinaryInitialPredicates: directOutput.ordinaryInitialPredicates,
            selectedInitialPredicates: directOutput.selectedInitialPredicates,
            specificationDefinitions: directOutput.specificationDefinitions,
            temporalObligations: Dictionary(uniqueKeysWithValues: try behavior.temporalProperties.compactMap { property in
                guard let obligations = try renderer.temporalObligations(property.expression) else { return nil }
                return (property.id, obligations)
            }),
            temporalBindingNames: renderer.bindings.binders,
            actionFailureOperators: directOutput.actionFailures, orderedActionFailures: directOutput.orderedActionFailures
        )
    }

    private func renderedDirectModuleSource(
        definitionsBeforeInstances: [TLAModuleSource.Section],
        definitionsAfterInstances: [String],
        renderedInstances: [TLAModuleSource.Section],
        recursiveFunctions: [TLAModuleSource.Section],
        renderedInvariants: [TLAModuleSource.Section],
        renderedTemporalProperties: [TLAModuleSource.Section],
        renderedConstraint: TLAModuleSource.Section?,
        renderedActionConstraint: TLAModuleSource.Section?,
        renderedActions: [DirectModuleAction],
        emittedActionCallNames: [CompiledActionCall: String],
        renderedRefinements: [String],
        renderedFormalModuleReplacements: [String],
        renderer: TLAEmitter,
        layout: DeclTable,
        behavior: CompiledBehavior,
        requiredStandardModules: Set<StandardModule>,
        importedNames: [String],
        instancesAfterBehavior: Bool
    ) throws -> DirectModuleOutput {
        let varNames = layout.variables.map(\.formalName)
        let isLibraryModule = varNames.isEmpty && renderedActions.isEmpty
        var standardModules = extendsModules
        standardModules += [.finiteSets, .sequences]
        if renderer.configuredInt64 != nil { standardModules.append(.integers) }
        standardModules += requiredStandardModules.sorted { $0.rawValue < $1.rawValue }
        if !symmetrySets.isEmpty { standardModules.append(.tlc) }
        var modules: [String] = []
        for module in standardModules.map(\.rawValue) + importedNames where !modules.contains(module) {
            modules.append(module)
        }
        var symmetryDefinitions: [String] = []
        let formalVariableSymbols = formalParameters
            .filter { $0.kind == .variable }
            .map(\.name)
        let symmetryParameterNames = try Dictionary(uniqueKeysWithValues: layout.parameters.map {
            ($0.reference, try renderer.binderName($0.binder))
        })
        for symmetry in symmetrySets {
            guard let permutations = symmetry.domain.renderedPermutations(parameterNames: symmetryParameterNames) else {
                throw CompilationDiagnostic(code: .unknownReference, stage: .rendering,
                    path: "symmetrySets.\(symmetry.variableName)", expected: "a rendered model parameter",
                    actual: "a missing parameter", nextSafeAction: "Use a model-owned parameter.")
            }
            symmetryDefinitions.append("Symm\(symmetry.variableName) == \(permutations)")
        }
        let declarations = TLAModuleSource.Declarations(
            wire: try renderer.configuredInt64.map { .syntax(try $0.definitionSyntax()) },
            constants: constantNames(including: try layout.parameters.map { try renderer.binderName($0.binder) }),
            assumptions: constants.sorted(by: { $0.name < $1.name }).map {
                .init($0.name, RenderedSpecification.renamingModelValues($0.value, names: modelValueSymbols))
            },
            symmetry: symmetryDefinitions, variables: varNames + formalVariableSymbols)
        typealias Section = TLAModuleSource.Section
        let instances = renderedInstances + (definitionsAfterInstances + renderedRefinements).map(Section.rendered)
        var lines: [Section] = []
        func completedSource() -> TLAModuleSource {
            var completed: [Section] = []
            func group(_ elements: [String]) {
                guard !elements.isEmpty else { return }
                completed += elements.map(Section.rendered)
                completed.append(.blank)
            }
            // Outlined definitions can contain a fold, so FoldRight comes first.
            if let foldRight = renderer.foldRightDefinition() { group([foldRight]) }
            group(renderer.stringOrderDefinitions())
            group(renderer.outlineDefinitions + (renderer.shapeOperators?.definitions ?? [])
                + renderer.checkedCallDeclarations())
            for replacement in renderedFormalModuleReplacements { group([replacement]) }
            for definition in definitionsBeforeInstances { completed += [definition, .blank] }
            if !recursiveFunctions.isEmpty { completed += recursiveFunctions + [.blank] }
            if !instancesAfterBehavior {
                for instance in instances { completed += [instance, .blank] }
            }
            completed += lines
            if instancesAfterBehavior && !isLibraryModule {
                for instance in instances { completed += [instance, .blank] }
            }
            return TLAModuleSource(name: name,
                headerComments: renderer.configuredInt64 == nil ? [] : [ConfiguredInt64.declaration],
                extends: modules, declarations: declarations, body: completed)
        }

        lines += try renderer.assumptions(behavior).map(Section.rendered)
        if behavior.assume != nil { lines.append(.blank) }

        var occupied = renderer.reservedNames.union(renderer.bindings.binders.values)
            .union(renderer.bindings.operatorNames.values)
            .union(layout.declarations.map(\.name)).union(layout.properties.map(\.formalName))
            .union(layout.variables.map(\.formalName))
            .union(layout.actions.map(\.renderedName))
            .union(renderedActions.flatMap(\.calls).map(\.renderedName))
        if !isLibraryModule, varNames.count > 1, !occupied.contains("vars") {
            lines.append(try .definition("vars", body: .tuple(varNames.map(TLAExpressionSource.reference))))
            lines.append(.blank)
            occupied.insert("vars")
        }
        var evaluationFailureDeclarations: [String] = []
        var actionFailures: [String: String] = [:]
        var orderedActionFailures: [String: [RenderedActionFailureSite]] = [:]
        var actionFailureReferences: [String] = []
        for index in behavior.enabledActionIndices {
            let renderedAction = renderedActions[index]
            guard !renderedAction.sourceName.isEmpty else { continue }
            let detailedFailureStart = evaluationFailureDeclarations.count
            let parameters = renderedAction.renderedParameters.joined(separator: ", ")
            let emittedName = renderedAction.renderedName
            lines += renderedAction.guardDefinitions.map(Section.rendered)
            lines.append(try .definition(emittedName, parameters: renderedAction.renderedParameters, body: renderedAction.renderedBody))
            let choiceFailure = try renderer.choiceFailure(behavior.actions[index].body)
            if let failure = choiceFailure {
                var failureName = "__SwiftTLAChoiceFailure\(index)"
                while occupied.contains(failureName) { failureName += "_" }
                let failureHeader = parameters.isEmpty ? failureName : "\(failureName)(\(parameters))"
                let declaration = "\(failureHeader) == \(failure)"
                lines.append(.rendered(declaration))
                evaluationFailureDeclarations.append(declaration)
                occupied.insert(failureName)
            }
            var overflowOccurrence = 0
            var divisionByZeroOccurrence = 0
            var negativeModuloOccurrence = 0
            var functionDomainOccurrence = 0
            var sequenceIndexOccurrence = 0
            var emptySequenceOccurrence = 0
            var noMatchingCaseOccurrence = 0
            var nextGuard = 0
            let scope = CandidateFailureScope(action: behavior.actions[index]) { bindings, predicate in
                var name = "__SwiftTLACandidateFails\(index)_\(nextGuard)"
                nextGuard += 1
                while !occupied.insert(name).inserted { name += "_" }
                var seen: Set<String> = []
                let parameters = try bindings.map(renderer.binderName).filter { seen.insert($0).inserted }
                let call = "\(name)(\(parameters.joined(separator: ", ")))"
                let declaration = "LOCAL \(call) == \(predicate)"
                evaluationFailureDeclarations.append(declaration)
                lines.append(.rendered(declaration))
                return call
            }
            let failures = try renderer.evaluationFailures(behavior.actions[index].body,
                retainingRHSBindings: orderedIntActionNames.contains(renderedAction.sourceName)
                    || (behavior.actions[index].bindings.isEmpty
                        && renderer.enums.integerAssignmentBinders(in: behavior.actions[index].body, requiresProjection: false) != nil),
                sharing: scope)
            var orderedSites: [RenderedActionFailureSite] = []
            for failure in failures {
                let occurrence: Int
                let failurePrefix: String
                let operandsPrefix: String?
                let operation: String?
                switch failure.kind {
                case .noMatchingCase:
                    occurrence = noMatchingCaseOccurrence
                    noMatchingCaseOccurrence += 1
                    failurePrefix = "__SwiftTLANoMatchingCaseFailure"
                    operandsPrefix = nil
                    operation = nil
                case .overflow(let name):
                    occurrence = overflowOccurrence
                    overflowOccurrence += 1
                    failurePrefix = "__SwiftTLAOverflowFailure"
                    operandsPrefix = "__SwiftTLAOverflowOperands"
                    operation = name.rawValue
                case .divisionByZero:
                    occurrence = divisionByZeroOccurrence
                    divisionByZeroOccurrence += 1
                    failurePrefix = "__SwiftTLADivisionByZeroFailure"
                    operandsPrefix = "__SwiftTLADivisionByZeroDivisor"
                    operation = nil
                case .negativeModuloDivisor:
                    occurrence = negativeModuloOccurrence
                    negativeModuloOccurrence += 1
                    failurePrefix = "__SwiftTLANegativeModuloDivisorFailure"
                    operandsPrefix = "__SwiftTLANegativeModuloDivisorValue"
                    operation = nil
                case .functionArgumentOutsideDomain:
                    occurrence = functionDomainOccurrence
                    functionDomainOccurrence += 1
                    failurePrefix = "__SwiftTLAFunctionArgumentOutsideDomainFailure"
                    operandsPrefix = nil
                    operation = nil
                case .sequenceIndexOutOfBounds:
                    occurrence = sequenceIndexOccurrence
                    sequenceIndexOccurrence += 1
                    failurePrefix = "__SwiftTLASequenceIndexOutOfBoundsFailure"
                    operandsPrefix = "__SwiftTLASequenceIndexOutOfBoundsOperands"
                    operation = nil
                case .emptySequence:
                    occurrence = emptySequenceOccurrence
                    emptySequenceOccurrence += 1
                    failurePrefix = "__SwiftTLAEmptySequenceFailure"
                    operandsPrefix = nil
                    operation = nil
                }
                let suffix = occurrence == 0 ? "\(index)" : "\(index)_\(occurrence)"
                var failureName = "\(failurePrefix)\(suffix)"
                while occupied.contains(failureName) { failureName += "_" }
                let failureHeader = parameters.isEmpty ? failureName : "\(failureName)(\(parameters))"
                let failureDeclaration = "\(failureHeader) == \(failure.predicate)"
                lines.append(.rendered(failureDeclaration))
                evaluationFailureDeclarations.append(failureDeclaration)
                occupied.insert(failureName)
                var retainedOperandsName: String?
                if let operandsPrefix {
                    guard let operands = failure.operands else {
                        throw CompiledValueType.diagnostic("rendering.evaluationFailure", "missing failure operands")
                    }
                    var operandsName = "\(operandsPrefix)\(suffix)"
                    while occupied.contains(operandsName) { operandsName += "_" }
                    let operandsHeader = parameters.isEmpty ? operandsName : "\(operandsName)(\(parameters))"
                    let operandsDeclaration = "\(operandsHeader) == \(operands)"
                    lines.append(.rendered(operandsDeclaration))
                    evaluationFailureDeclarations.append(operandsDeclaration)
                    occupied.insert(operandsName)
                    retainedOperandsName = operandsName
                }
                orderedSites.append(.init(predicate: failureName, operation: operation, operands: retainedOperandsName))
                if let operation {
                    var operationName = "__SwiftTLAOverflowOperation\(suffix)"
                    while occupied.contains(operationName) { operationName += "_" }
                    let operationHeader = parameters.isEmpty ? operationName : "\(operationName)(\(parameters))"
                    let declaration = "\(operationHeader) == \"\(operation)\""
                    lines.append(.rendered(declaration))
                    evaluationFailureDeclarations.append(declaration)
                    occupied.insert(operationName)
                }
                if let prefix = failure.rhsBindingsBefore {
                    var beforeName = "__SwiftTLAOverflowBefore\(suffix)"
                    while occupied.contains(beforeName) { beforeName += "_" }
                    let beforeHeader = parameters.isEmpty ? beforeName : "\(beforeName)(\(parameters))"
                    let before = renderRHSBindingPrefix(prefix)
                    let declaration = "\(beforeHeader) == (IF \(failureHeader) THEN \(before) ELSE <<>>)"
                    lines.append(.rendered(declaration))
                    evaluationFailureDeclarations.append(declaration)
                    occupied.insert(beforeName)
                }
            }
            if behavior.actions[index].bindings.isEmpty,
               let history = renderer.fullAlternativeFailureHistory(
                   behavior.actions[index].body, ordinal: behavior.actions[index].id.ordinal) {
                var historyName = "__SwiftTLAActionFailureHistory\(index)"
                while occupied.contains(historyName) { historyName += "_" }
                let historyHeader = parameters.isEmpty ? historyName : "\(historyName)(\(parameters))"
                lines.append(.rendered("\(historyHeader) == \(history)"))
                occupied.insert(historyName)
            }
            // Preserve callback precedence without imposing a traversal order on independent alternatives.
            if behavior.actions[index].body.emitsAtMostOneCandidate,
               orderedSites.contains(where: { $0.operation != nil }),
               try choiceFailure == nil || renderer.choiceIsOrderedByCheckedCall(behavior.actions[index].body) {
                orderedActionFailures[emittedName] = orderedSites
            }
            for call in renderedAction.calls where call.arguments.isEmpty == false {
                lines.append(.rendered("\(call.renderedName) == \(formalActionCall(named: emittedName, arguments: call.arguments))"))
            }
            let aggregate = try renderer.anyFailurePredicate(behavior.actions[index].body, sharing: scope)
            guard aggregate != nil || evaluationFailureDeclarations.count == detailedFailureStart else {
                throw CompiledValueType.diagnostic("rendering.anyEvaluationFailure",
                    "an action failure has no aggregate predicate")
            }
            // An empty row records a checked frame. An absent row means the exporter has no such evidence.
            if aggregate == nil, behavior.actions[index].body.hasOnlyTotalFrameOperations() {
                orderedActionFailures[emittedName] = []
            }
            if let aggregate {
                var name = "__SwiftTLAAnyEvaluationFailure\(index)"
                while occupied.contains(name) { name += "_" }
                let header = parameters.isEmpty ? name : "\(name)(\(parameters))"
                let declaration = "\(header) == \(aggregate)"
                lines.append(.rendered(declaration))
                evaluationFailureDeclarations.append(declaration)
                actionFailures[emittedName] = name
                actionFailureReferences.append(try renderer.actionReference(behavior.actions[index].id, named: name))
                occupied.insert(name)
            }
        }
        let evaluationInvariant: String?
        if actionFailureReferences.isEmpty {
            evaluationInvariant = nil
        } else {
            var name = "__SwiftTLAEvaluationOK"
            while occupied.contains(name) { name += "_" }
            let declaration = "\(name) == " + actionFailureReferences.map { "~(\($0))" }.joined(separator: " /\\ ")
            lines.append(.rendered(declaration))
            evaluationFailureDeclarations.append(declaration)
            evaluationInvariant = name
        }
        lines.append(.blank)

        lines.append(contentsOf: renderedInvariants)
        if !renderedInvariants.isEmpty { lines.append(.blank) }
        if let renderedConstraint {
            lines.append(renderedConstraint)
            lines.append(.blank)
        }
        if let renderedActionConstraint {
            lines.append(renderedActionConstraint)
            lines.append(.blank)
        }
        guard !isLibraryModule else {
            return DirectModuleOutput(source: completedSource(), evaluationFailureDeclarations: evaluationFailureDeclarations,
                evaluationInvariant: evaluationInvariant, initialFailureAggregate: nil, initialFailureRecord: nil,
                actionFailures: actionFailures, orderedActionFailures: orderedActionFailures)
        }

        let initializations = Dictionary(
            uniqueKeysWithValues: behavior.initializations.map {
                ($0.variable, $0.initialization)
            }
        )
        let intStateVariables = Set(layout.variables.filter {
            $0.resolvedValueType.map { $0 == .int } ?? ($0.generatedSwiftType == "Int")
        }.map(\.id))
        // Keep exact Swift bounds lazy for TLC's Int32-valued states.
        func intStatePredicate(_ name: String) -> String {
            if let integers = renderer.configuredInt64 { return "\(integers.inRange)(\(name))" }
            let small = "(\(name) >= \(TLAValue.int(Int(Int32.min)).description) /\\ \(name) <= \(TLAValue.int(Int(Int32.max)).description))"
            let allowed = "\(name) \\in \(TLAValue.int(Int.min).description)..\(TLAValue.int(Int.max).description)"
            return "(IF \(small) THEN TRUE ELSE \(allowed))"
        }
        var initialPredicates = try layout.variables.map { variable -> TLAExpressionSource in
            let name = variable.formalName
            guard let initialization = initializations[variable.id] else {
                throw CompilationDiagnostic(
                    code: .compilationIdentityMismatch,
                    stage: .rendering,
                    path: "variables.\(name).initialization",
                    expected: "a compiled initializer for this declared variable",
                    actual: "the compiled layout has no matching initializer",
                    nextSafeAction: "Compile the source model again."
                )
            }
            switch initialization {
            case .value(let expression):
                let assignment = try TLAExpressionSource.reference(name).infix(.equal, renderer.stateSource(expression))
                return try renderer.evaluationDefined(expression)
                    .map { TLAExpressionSource.text($0).ifThen(assignment, otherwise: .literal(.bool(false))) } ?? assignment
            case .memberOf(let set):
                let literal = set.computation
                let defined = try renderer.evaluationDefined(set)
                func guarded(_ predicate: TLAExpressionSource) -> TLAExpressionSource {
                    defined.map { TLAExpressionSource.text($0).ifThen(predicate, otherwise: .literal(.bool(false))) } ?? predicate
                }
                if case .randomSubset = literal.operation {
                    let count = try renderer.state(literal.children[0])
                    let domain = try renderer.state(literal.children[1])
                    return guarded(.text("(\(count) > 0 /\\ \(name) \\in \(domain))"))
                }
                func isRecord(_ expression: IRExpr) -> Bool {
                    var value = expression
                    while case .convert = value.operation { value = value.children[0] }
                    switch value.operation {
                    case .recordLiteral, .value(.record): return true
                    default: return false
                    }
                }
                let unionMembers: Bool = if case .set(let element) = literal.resultType {
                    element.unionAlternatives != nil
                } else {
                    false
                }
                let alternatives: [String]? = switch literal.operation {
                case .value(.set(let values)) where values.contains(where: {
                    if case .record = $0 { return true }
                    return false
                }):
                    try values.map { try renderer.literal($0) }
                case .setLiteral where unionMembers || literal.children.contains(where: isRecord):
                    try literal.children.map { try renderer.state($0) }
                default: nil
                }
                if let alternatives {
                    let alternatives = alternatives.sorted().map { "\(name) = \($0)" }
                    return guarded(.text(alternatives.isEmpty ? "FALSE" : "(\(alternatives.joined(separator: " \\/ ")))"))
                }
                return try guarded(.reference(name).infix(.member, renderer.stateSource(set)))
            }
        }
        initialPredicates += layout.variables.filter { intStateVariables.contains($0.id) }
            .map { .text(intStatePredicate($0.formalName)) }
        let ordinaryInitialPredicates = behavior.initialInvariant == nil ? [] : initialPredicates
        var selectedInitialInvariant: CompiledStatePredicate?
        if let selected = behavior.initialInvariant {
            guard let invariant = behavior.invariants.first(where: { $0.id == selected }) else {
                throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                    path: "initialStates", expected: "the selected compiled invariant",
                    actual: "missing invariant", nextSafeAction: "Compile the model again from its current source.")
            }
            selectedInitialInvariant = invariant
            if let guard_ = try renderer.evaluationDefined(invariant.predicate.expression) {
                initialPredicates.append(.text(guard_).ifThen(.reference(invariant.name), otherwise: .literal(.bool(false))))
            } else {
                initialPredicates.append(.reference(invariant.name))
            }
        }
        lines.append(try RenderedSpecificationDefinition.initialization(predicates: initialPredicates))
        lines.append(.blank)

        // shortcut: prefixes without a definedness rule still need outcome lowering.
        func isTotalInitialExpression(_ expression: IRExpr) -> Bool {
            switch expression.operation {
            case .value, .stateVariable, .controlLocation:
                return true
            case .boundValue(let binder):
                // Model parameters are bound before Init. Local binders depend on their enclosing expression.
                return expression.children.isEmpty && layout.parameters.contains { $0.binder == binder }
            case .integerSet, .stringSet, .typeParameterValues:
                return expression.children.isEmpty
            case .convert, .setLiteral, .integerRange, .equal, .ifThenElse:
                return expression.children.allSatisfy(isTotalInitialExpression)
            default:
                return false
            }
        }
        for (index, variable) in layout.variables.enumerated() {
            guard case .memberOf(let set) = initializations[variable.id],
                  case .randomSubset = set.computation.operation,
                  set.computation.children.count == 2,
                  isTotalInitialExpression(set.computation.children[0]),
                  layout.variables.prefix(index).allSatisfy({ prior in
                      guard let initialization = initializations[prior.id] else { return false }
                      switch initialization {
                      case .value(let expression), .memberOf(let expression):
                          return isTotalInitialExpression(expression)
                      }
                  }) else { continue }
            var name = "__SwiftTLAInitialRandomSubsetCountFailure\(index)"
            while occupied.contains(name) { name += "_" }
            occupied.insert(name)
            var failedCount = "__SwiftTLAInitialFailedCount\(index)"
            while occupied.contains(failedCount) { failedCount += "_" }
            occupied.insert(failedCount)
            var prefixNames: [VariableID: String] = [:]
            for prior in layout.variables.prefix(index) {
                var binder = "__SwiftTLAInitialValue\(prior.id.ordinal)"
                while occupied.contains(binder) { binder += "_" }
                occupied.insert(binder)
                prefixNames[prior.id] = binder
            }
            let count = try renderer.state(set.computation.children[0], stateNames: prefixNames)
            var relation = "(\(failedCount) < 0 /\\ \(failedCount) = \(count))"
            for prior in layout.variables.prefix(index).reversed() {
                let binder = prefixNames[prior.id]!
                if intStateVariables.contains(prior.id) {
                    relation = "(IF \(intStatePredicate(binder)) THEN \(relation) ELSE FALSE)"
                }
                switch initializations[prior.id]! {
                case .value(let expression):
                    relation = "(LET \(binder) == \(try renderer.state(expression, stateNames: prefixNames)) IN \(relation))"
                case .memberOf(let expression):
                    relation = "(\\E \(binder) \\in \(try renderer.state(expression, stateNames: prefixNames)): \(relation))"
                }
            }
            lines.append(.rendered("\(name)(\(failedCount)) == \(relation)"))
        }
        var initialFailurePredicates: [String] = []
        var initialFailureRecordExpressions: [String] = []
        var initialFailureEventExpressions: [String] = []
        let requiredInitialFailures = InitialIntFailureObservation.required(
            behavior, layout: layout)
        var initialFailureRecordEligible = selectedInitialInvariant == nil
        func appendInitialEvaluationFailures(
            _ expression: IRExpr,
            after prefix: ArraySlice<(variable: VariableID, initialization: CompiledVariableInitialization)>,
            namePrefix: String,
            site: (variable: VariableID, initialization: CompiledVariableInitialization)?
        ) throws {
            let siteOrdinal = site?.variable.ordinal
            let indexSuffix = siteOrdinal.map(String.init) ?? ""
            for prior in prefix {
                let expression: IRExpr = switch prior.initialization {
                case .value(let expression), .memberOf(let expression): expression
                }
                let defined = try renderer.evaluationDefined(expression)
                guard isTotalInitialExpression(expression) || defined != nil else { return }
            }
            let occupiedBeforePrefix = occupied
            var prefixNames: [VariableID: String] = [:]
            for prior in prefix {
                var binder = "__SwiftTLAInitialValue\(prior.variable.ordinal)"
                while occupied.contains(binder) { binder += "_" }
                occupied.insert(binder)
                prefixNames[prior.variable] = binder
            }
            var occurrences: [String: Int] = [:]
            let arguments = prefix.compactMap { prefixNames[$0.variable] }.joined(separator: ", ")
            let parameters = arguments.isEmpty ? "" : "(\(arguments))"
            var reachedPrefixes: [(call: String, declaration: String)] = []
            let failures = try renderer.expressionEvaluationFailures(expression, stateNames: prefixNames) { condition in
                var name = "__SwiftTLA\(namePrefix)Reached\(indexSuffix)_\(reachedPrefixes.count)"
                while occupied.contains(name) { name += "_" }
                occupied.insert(name)
                let call = name + parameters
                let definition = "\(call) == \(condition)"
                reachedPrefixes.append((call, definition))
                lines.append(.rendered(definition))
                return call
            }
            if failures.isEmpty {
                switch site?.initialization {
                case .none, .some(.memberOf(_)): occupied = occupiedBeforePrefix
                case .some(.value(_)): break
                }
            }
            for failure in failures {
                let stem: String
                let operation: String?
                switch failure.kind {
                case .noMatchingCase:
                    stem = "NoMatchingCase"
                    operation = nil
                case .overflow(let kind):
                    stem = "Overflow"
                    operation = kind.rawValue
                case .divisionByZero:
                    stem = "DivisionByZero"
                    operation = nil
                case .negativeModuloDivisor:
                    stem = "NegativeModuloDivisor"
                    operation = nil
                case .functionArgumentOutsideDomain:
                    stem = "FunctionArgumentOutsideDomain"
                    operation = nil
                case .sequenceIndexOutOfBounds:
                    stem = "SequenceIndexOutOfBounds"
                    operation = nil
                case .emptySequence:
                    stem = "EmptySequence"
                    operation = nil
                }
                let occurrence = occurrences[stem, default: 0]
                occurrences[stem] = occurrence + 1
                let suffix = indexSuffix + (occurrence == 0 ? "" : "_\(occurrence)")
                var name = "__SwiftTLA\(namePrefix)\(stem)Failure\(suffix)"
                while occupied.contains(name) { name += "_" }
                occupied.insert(name)
                let operandsName: String?
                if failure.operands != nil {
                    var name = "__SwiftTLA\(namePrefix)FailedOperands\(suffix)"
                    while occupied.contains(name) { name += "_" }
                    occupied.insert(name)
                    operandsName = name
                } else {
                    operandsName = nil
                }
                var relation = failure.predicate
                var selection = failure.predicate
                var record: String?
                var events: String?
                if case .overflow(.addition) = failure.kind,
                   let siteOrdinal, let operands = failure.operands {
                    let before = layout.variables.filter { prefixNames[$0.id] != nil }
                        .sorted { FormalStringIdentity.less($0.formalName, $1.formalName) }
                        .map { variable in
                            "[name |-> \(TLAValue.string(variable.formalName)), value |-> \(prefixNames[variable.id]!)]"
                        }.joined(separator: ", ")
                    let event = "[site |-> \(siteOrdinal), kind |-> \"integerOverflow.addition\", operands |-> \(operands), before |-> <<\(before)>>]"
                    record = "(IF \(failure.predicate) THEN \(event) ELSE FALSE)"
                    if requiredInitialFailures.events {
                        events = "(IF \(failure.predicate) THEN {\(event)} ELSE {})"
                    }
                } else {
                    initialFailureRecordEligible = false
                }
                if let operandsName, let operands = failure.operands {
                    relation = "(IF \(failure.predicate) THEN \(operandsName) = \(operands) ELSE FALSE)"
                }
                for prior in prefix.reversed() {
                    let binder = prefixNames[prior.variable]!
                    if intStateVariables.contains(prior.variable) {
                        let predicate = intStatePredicate(binder)
                        relation = "(IF \(predicate) THEN \(relation) ELSE FALSE)"
                        selection = "(IF \(predicate) THEN \(selection) ELSE FALSE)"
                        record = record.map { "(IF \(predicate) THEN \($0) ELSE FALSE)" }
                        events = events.map { "(IF \(predicate) THEN \($0) ELSE {})" }
                    }
                    switch prior.initialization {
                    case .value(let expression):
                        let value = try renderer.state(expression, stateNames: prefixNames)
                        let bound = "(LET \(binder) == \(value) IN \(relation))"
                        let selected = "(LET \(binder) == \(value) IN \(selection))"
                        record = record.map { "(LET \(binder) == \(value) IN \($0))" }
                        events = events.map { "(LET \(binder) == \(value) IN \($0))" }
                        let defined = try renderer.evaluationDefined(expression, stateNames: prefixNames)
                        relation = defined
                            .map { "(IF \($0) THEN \(bound) ELSE FALSE)" } ?? bound
                        selection = defined
                            .map { "(IF \($0) THEN \(selected) ELSE FALSE)" } ?? selected
                        if let defined {
                            record = record.map { "(IF \(defined) THEN \($0) ELSE FALSE)" }
                            events = events.map { "(IF \(defined) THEN \($0) ELSE {})" }
                        }
                    case .memberOf(let expression):
                        initialFailureRecordEligible = false
                        record = nil
                        let domain = try renderer.state(expression, stateNames: prefixNames)
                        let bound = "(\\E \(binder) \\in \(domain): \(relation))"
                        let selected = "(\\E \(binder) \\in \(domain): \(selection))"
                        let defined = try renderer.evaluationDefined(expression, stateNames: prefixNames)
                        relation = defined
                            .map { "(IF \($0) THEN \(bound) ELSE FALSE)" } ?? bound
                        selection = defined
                            .map { "(IF \($0) THEN \(selected) ELSE FALSE)" } ?? selected
                        events = events.map { "UNION {\($0) : \(binder) \\in \(domain)}" }
                        if let defined { events = events.map { "(IF \(defined) THEN \($0) ELSE {})" } }
                    }
                }
                initialFailurePredicates.append(selection)
                if let record { initialFailureRecordExpressions.append(record) }
                if let events { initialFailureEventExpressions.append(events) }
                let parameters = operandsName.map { "(\($0))" } ?? ""
                let declaration = "\(name)\(parameters) == \(relation)"
                lines.append(.rendered(declaration))
                if let operation {
                    var operationName = "__SwiftTLA\(namePrefix)OverflowOperation\(suffix)"
                    while occupied.contains(operationName) { operationName += "_" }
                    occupied.insert(operationName)
                    lines.append(try .definition(operationName, body: .literal(.string(operation))))
                }
            }
        }
        for (index, initialization) in behavior.initializations.enumerated() {
            let expression: IRExpr = switch initialization.initialization {
            case .value(let value): value
            case .memberOf(let domain): domain
            }
            try appendInitialEvaluationFailures(expression,
                after: behavior.initializations.prefix(index), namePrefix: "Initial",
                site: initialization)
        }
        if let selectedInitialInvariant {
            try appendInitialEvaluationFailures(selectedInitialInvariant.predicate.expression,
                after: behavior.initializations[...], namePrefix: "SelectedInitial", site: nil)
        }
        let initialFailureAggregate: String?
        if initialFailurePredicates.isEmpty {
            initialFailureAggregate = nil
        } else {
            var name = "__SwiftTLAAnyInitialEvaluationFailure"
            while occupied.contains(name) { name += "_" }
            occupied.insert(name)
            lines.append(.rendered("\(name) == " + initialFailurePredicates.map { "(\($0))" }.joined(separator: " \\/ ")))
            initialFailureAggregate = name
        }
        let initialFailureRecord: String?
        let requiresInitialFailureRecord = initialFailureRecordEligible
            && !initialFailureRecordExpressions.isEmpty
            && initialFailureRecordExpressions.count == initialFailurePredicates.count
            && behavior.initializations.allSatisfy({ if case .value = $0.initialization { true } else { false } })
        if requiresInitialFailureRecord {
            var name = "__SwiftTLASelectedInitialFailureRecord"
            while occupied.contains(name) { name += "_" }
            occupied.insert(name)
            let selected = Array(zip(initialFailurePredicates, initialFailureRecordExpressions)).reversed()
                .reduce("FALSE") { rest, entry in
                    "(IF \(entry.0) THEN \(entry.1) ELSE \(rest))"
                }
            lines.append(.rendered("\(name) == \(selected)"))
            initialFailureRecord = name
        } else {
            initialFailureRecord = nil
        }
        if requiredInitialFailures.events {
            guard !initialFailureEventExpressions.isEmpty,
                  initialFailureEventExpressions.count == initialFailurePredicates.count else {
                throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                    path: "tla.initialEvaluationFailureEvents",
                    expected: "one event set for every checked initial failure site",
                    actual: "an initial failure event set is missing",
                    nextSafeAction: "Regenerate the TLA+ initial failure event sets.")
            }
            var name = "__SwiftTLAInitialFailureEvents"
            while occupied.contains(name) { name += "_" }
            occupied.insert(name)
            lines.append(.rendered("\(name) == UNION {\(initialFailureEventExpressions.joined(separator: ", "))}"))
        }
        if lines.last != .blank { lines.append(.blank) }

        let invocations = renderedActions
            .filter { $0.sourceName.isEmpty == false }
            .flatMap { $0.symbolicInvocation.map { [$0] } ?? $0.calls.map { .reference($0.renderedName) } }
        if let next = try Section.next(invocations: invocations) { lines.append(next) }
        lines.append(.blank)

        let specifications = [(layout.specificationName, behavior.fairness)]
            + behavior.fairnessProfiles.map { ($0.operatorName, $0.fairness) }
        let specificationDefinitions = try specifications.map { name, fairness in
            let clauses = try fairness.map {
                try renderer.fairness($0, variables: varNames, actionCalls: emittedActionCallNames)
            }
            return RenderedSpecificationDefinition(name: name, frame: varNames, fairness: clauses)
        }
        for definition in specificationDefinitions {
            lines.append(try definition.source())
            lines.append(.blank)
        }
        for view in behavior.validationViews {
            lines.append(try .definition("__SwiftTLAView\(view.index)", body: renderer.stateSource(view.expression)))
        }
        for postcondition in behavior.validationPostconditions {
            lines.append(try .definition(postcondition.name, body: renderer.stateSource(postcondition.expression)))
        }
        if !behavior.validationViews.isEmpty || !behavior.validationPostconditions.isEmpty {
            lines.append(.blank)
        }
        lines.append(contentsOf: renderedTemporalProperties)
        if !renderedTemporalProperties.isEmpty { lines.append(.blank) }
        return DirectModuleOutput(source: completedSource(), evaluationFailureDeclarations: evaluationFailureDeclarations,
            evaluationInvariant: evaluationInvariant, initialFailureAggregate: initialFailureAggregate,
            initialFailureRecord: initialFailureRecord, actionFailures: actionFailures, orderedActionFailures: orderedActionFailures,
            ordinaryInitialPredicates: ordinaryInitialPredicates,
            selectedInitialPredicates: selectedInitialInvariant == nil ? nil : initialPredicates,
            specificationDefinitions: specificationDefinitions)
    }

    func tlcConfiguration(specificationName: String, behavior: CompiledBehavior, replacements: [TLCModuleReplacement],
        refinementNames: [String], hasState: Bool) -> TLCConfiguration {
        var lines: [TLCDeclaration] = constants.sorted(by: { $0.name < $1.name }).map {
            .constant($0.name, $0.value)
        }
        for replacement in replacements {
            lines.append(.replacement(replacement.operatorName, module: replacement.moduleName,
                target: replacement.definitionName))
        }
        for name in modelValueNames.subtracting(constants.map(\.name)).sorted() {
            lines.append(.constant(modelValueSymbols[name] ?? name, .constant(name)))
        }
        if behavior.constraint != nil { lines.append(.constraint("StateConstraint")) }
        if behavior.actionConstraint != nil { lines.append(.actionConstraint("ActionConstraint")) }
        let assumptionsOnly = !hasState && behavior.actions.isEmpty
            && behavior.invariants.isEmpty && behavior.reachabilityProperties.isEmpty
            && behavior.temporalProperties.isEmpty && refinementNames.isEmpty && behavior.assume != nil
            && behavior.constraint == nil && behavior.actionConstraint == nil && behavior.fairness.isEmpty
        return TLCConfiguration(
            specificationName: specificationName, assumptionsOnly: assumptionsOnly,
            declarations: lines,
            checkDeadlock: assumptionsOnly ? false : behavior.checkDeadlock,
            invariants: behavior.invariants.map(\.name),
            reachabilityProperties: behavior.reachabilityProperties.map(\.name),
            properties: behavior.temporalProperties.map(\.name),
            refinements: refinementNames,
            symmetry: symmetrySets.map { "Symm\($0.variableName)" },
            viewOperators: behavior.validationViews.map { "__SwiftTLAView\($0.index)" },
            postconditionOperators: behavior.validationPostconditions.map(\.name)
        )
    }

}
