import Foundation
import Crypto
import SwiftTLA

/// Verification output rendered once and reusable by exporters and TLC checks.
public struct RenderedSpecification: Sendable {
    /// The concrete machine owns the selection even when linked refinements give the bundle a new identity.
    package internal(set) var compiledValidation: (name: String, model: CompilationIdentity)?
    /// Each selected one-send contract owns a separate, one-step TLC check.
    public private(set) var publicActionChecks: [RenderedPublicActionCheck] = []
    private let actionFailureOperators: [String: String]
    private let orderedActionFailures: [String: [RenderedActionFailureSite]]
    private let root: FramedModuleBundle
    public var tlaBundle: TLAModuleBundle { root.bundle }
    let configuration: TLCConfiguration
    private let constantValues: [ConstantDecl]
    private let parameterNames: Set<String>
    private let configurationNamespaceSources: [String]
    private let configurationDefinitionNames: Set<String>
    /// Model-value aliases used by configured operators, absent from the refinement template.
    private let configurationModelValueSymbols: [String: String]
    private let refinementModule: FramedModuleBundle
    private let initialEvaluationFailure: String?
    private let initialEvaluationFailureRecord: String?
    public let actions: [RenderedAction]
    private let renderedPlusCalModule: Result<FramedModuleBundle, CompilationDiagnostic>?
    private let renderedPlusCalProfiles: [String: Result<FramedModuleBundle, CompilationDiagnostic>]
    private let plusCalInitialSelection: PlusCalInitialSelectionNames?
    let fairnessProfileOperators: [String: String]
    package let temporalObligations: [String: [_RenderedTemporalObligation]]

    private init(root tlaModule: FramedModuleBundle, configuration: TLCConfiguration, constantValues: [ConstantDecl],
                 parameterNames: Set<String>, configurationNamespaceSources: [String]? = nil,
                 configurationDefinitionNames: Set<String> = [],
                 configurationModelValueSymbols: [String: String] = [:],
                 refinementModule: FramedModuleBundle? = nil,
                 initialEvaluationFailure: String? = nil, initialEvaluationFailureRecord: String? = nil,
                 actionFailureOperators: [String: String] = [:], orderedActionFailures: [String: [RenderedActionFailureSite]] = [:],
                 actions: [RenderedAction],
                 renderedPlusCalModule: Result<FramedModuleBundle, CompilationDiagnostic>?,
                 renderedPlusCalProfiles: [String: Result<FramedModuleBundle, CompilationDiagnostic>] = [:],
                 plusCalInitialSelection: PlusCalInitialSelectionNames? = nil,
                 fairnessProfileOperators: [String: String] = [:],
                 temporalObligations: [String: [_RenderedTemporalObligation]] = [:]) throws {
        let tlaBundle = tlaModule.bundle
        var constantValues = constantValues
        let knownNames = Set(constantValues.map(\.name)).union(configurationModelValueSymbols.values)
        for case .constant(let name, .constant(let value)) in configuration.declarations
            where !knownNames.contains(name) {
            constantValues.append(.init(name, .constant(value)))
        }
        var declarations = configuration.declarations
        var configuredDefinitions: [String] = []
        var mathematicalDefinitions: [String] = []
        var prefix = "__SwiftTLAParameter"
        // Runtime configuration values are data, not a declaration namespace.
        var namespaceSources: [String]
        if let configurationNamespaceSources {
            namespaceSources = configurationNamespaceSources
        } else {
            namespaceSources = tlaBundle.files.map(\.tla)
            if case .success(let module)? = renderedPlusCalModule { namespaceSources += module.bundle.files.map(\.tla) }
            for result in renderedPlusCalProfiles.values {
                if case .success(let module) = result { namespaceSources += module.bundle.files.map(\.tla) }
            }
        }
        let sources = namespaceSources + (refinementModule?.bundle.files.map(\.tla) ?? []) + constantValues.map(\.name)
        while sources.contains(where: { $0.contains(prefix) }) { prefix += "_" }
        var configuredSymbols = configurationModelValueSymbols
        var modelValueNames = configuredSymbols
        for binding in constantValues.sorted(by: { $0.name < $1.name }) {
            if case .constant(let value) = binding.value, modelValueNames[value] == nil {
                modelValueNames[value] = binding.name
            }
        }
        var newSymbols: [String] = []
        for (index, constant) in constantValues.enumerated() {
            let configuredValue: String?
            if tlaBundle.usesConfiguredInt64, parameterNames.contains(constant.name),
               case .int(let integer) = constant.value {
                configuredValue = ConfiguredInt64.literal(integer)
            } else {
                configuredValue = nil
            }
            guard configuredValue != nil || !constant.value.isTLCConfigurationLiteral else { continue }
            let assignment = TLCDeclaration.constant(constant.name, constant.value)
            guard let position = declarations.firstIndex(of: assignment) else { continue }
            let definition = "\(prefix)\(index)"
            // CFG literals may contain bare model values. An operator in the module needs a name for each one.
            let values = CompiledValue.modelValueNames(in: [CompiledValue(formal: constant.value)])
            for value in values.sorted() where modelValueNames[value] == nil {
                let symbol = "\(prefix)ModelValue\(configuredSymbols.count)"
                configuredSymbols[value] = symbol
                modelValueNames[value] = symbol
                newSymbols.append(symbol)
                declarations.append(.constant(symbol, .constant(value)))
            }
            let mathematicalValue = Self.renamingModelValues(constant.value, names: modelValueNames).description
            configuredDefinitions.append("\(definition) == \(configuredValue ?? mathematicalValue)")
            mathematicalDefinitions.append("\(definition) == \(mathematicalValue)")
            declarations[position] = .replacement(constant.name, module: nil, target: definition)
        }
        let configuration = TLCConfiguration(behavior: configuration.behavior,
            specificationName: configuration.specificationName, assumptionsOnly: configuration.assumptionsOnly,
            declarations: declarations, checkDeadlock: configuration.checkDeadlock,
            intrinsicInvariants: configuration.intrinsicInvariants,
            invariants: configuration.invariants, reachabilityProperties: configuration.reachabilityProperties,
            properties: configuration.properties, refinements: configuration.refinements, initialAndNextRefinements: configuration.initialAndNextRefinements,
            symmetry: configuration.symmetry, derivedSymmetry: configuration.derivedSymmetry,
            viewOperators: configuration.viewOperators, view: configuration.view,
            postconditionOperators: configuration.postconditionOperators, postcondition: configuration.postcondition)
        func configured(_ module: FramedModuleBundle, using moduleConfiguration: TLCConfiguration) throws -> FramedModuleBundle {
            let definitions = module.bundle.usesConfiguredInt64 ? configuredDefinitions : mathematicalDefinitions
            guard !definitions.isEmpty else {
                if module.bundle.root.cfg != nil { return module }
                return module.configured(try moduleConfiguration.render(usesSymmetryReduction: false))
            }
            let constants = newSymbols.isEmpty ? [] : [TLAModuleSource.names(.constants, newSymbols)]
            return try module.appending(constants + definitions, cfg: try moduleConfiguration.render(usesSymmetryReduction: false))
        }
        let plusCalConfiguration = try Self.selectingPlusCalChecks(
            Set(configuration.invariants + configuration.reachabilityProperties + configuration.properties + configuration.refinements),
            checkDeadlock: configuration.checkDeadlock, configuration: configuration,
            profileOperators: fairnessProfileOperators, initialSelection: plusCalInitialSelection)
        func configuredResult(_ result: Result<FramedModuleBundle, CompilationDiagnostic>) throws
            -> Result<FramedModuleBundle, CompilationDiagnostic> {
            switch result {
            case .success(let module): return .success(try configured(module, using: plusCalConfiguration))
            case .failure(let diagnostic): return .failure(diagnostic)
            }
        }
        root = try configured(tlaModule, using: configuration)
        self.configuration = configuration
        self.constantValues = constantValues
        self.parameterNames = parameterNames
        self.configurationNamespaceSources = namespaceSources
        self.configurationDefinitionNames = configurationDefinitionNames.union(
            constantValues.indices.map { "\(prefix)\($0)" }).union(newSymbols)
        self.configurationModelValueSymbols = configuredSymbols
        self.refinementModule = refinementModule ?? tlaModule
        self.actionFailureOperators = actionFailureOperators
        self.orderedActionFailures = orderedActionFailures
        self.initialEvaluationFailure = initialEvaluationFailure
        self.initialEvaluationFailureRecord = initialEvaluationFailureRecord
        self.actions = actions
        self.renderedPlusCalModule = try renderedPlusCalModule.map(configuredResult)
        self.renderedPlusCalProfiles = try renderedPlusCalProfiles.mapValues(configuredResult)
        self.plusCalInitialSelection = plusCalInitialSelection
        self.fairnessProfileOperators = fairnessProfileOperators
        self.temporalObligations = temporalObligations.mapValues { obligations in
            obligations.sorted {
                ($0.initialCondition, $0.property) < ($1.initialCondition, $1.property)
            }
        }
    }

    /// The rendered program's artifacts; this does not compile or interpret a model.
    package init(_generatedModule source: TLAModuleSource, compilationIdentity: String,
                 declarations: [TLCDeclaration], _generatedConstants: [ConstantDecl], checkDeadlock: Bool, _generatedIntegerBitWidth: Int,
                 _generatedIntrinsicInvariants: [String],
                 invariants: [String], reachabilityProperties: [String], properties: [String], refinements: [String],
                 symmetry: [String], _derivedSymmetry: String? = nil, viewOperators: [String] = [],
                 postconditionOperators: [String] = [], actions: [RenderedAction], _generatedPlusCal: Result<TLAModuleSource, CompilationDiagnostic>? = nil,
                 _generatedPlusCalProfiles: [String: Result<TLAModuleSource, CompilationDiagnostic>] = [:],
                 _generatedPlusCalInitialSelection: PlusCalInitialSelectionNames? = nil,
                 _assumptionsOnly: Bool = false, _behaviorSpecificationName: String = "Spec",
                 _generatedParameters: [(name: String, value: TLAValue)] = [],
                 _generatedImports: [(name: String, source: String, structuralPath: [String])] = [],
                 _generatedDependencies: [(importingModule: String, importedModule: String, structuralPath: [String])] = [],
                 _generatedFairnessProfileOperators: [String: String] = [:],
                 _generatedInitialEvaluationFailure: String? = nil,
                 _generatedInitialEvaluationFailureRecord: String? = nil,
                 _generatedActionFailureOperators: [String: String] = [:],
                 _generatedOrderedActionFailures: [String: [(predicate: String, operation: String?, operands: String?)]] = [:],
                 _generatedTemporalObligations: [String: [_RenderedTemporalObligation]] = [:]) throws {
        guard _generatedIntegerBitWidth == Int.bitWidth else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                path: "generatedIntegerBitWidth", expected: "target Int width \(Int.bitWidth)",
                actual: "generated Int width \(_generatedIntegerBitWidth)",
                nextSafeAction: "Regenerate the model for the target architecture.")
        }
        let declarations = declarations + _generatedParameters.map { .constant($0.name, $0.value) }
        if _assumptionsOnly && (checkDeadlock || !invariants.isEmpty || !reachabilityProperties.isEmpty
            || !properties.isEmpty || !refinements.isEmpty || !symmetry.isEmpty || !actions.isEmpty) {
            throw CompilationDiagnostic(code: .unknownReference, stage: .rendering,
                path: "assumption-only export", expected: "assumptions without state-machine checks",
                actual: "state-machine selection", nextSafeAction: "Remove state checks from this state-free model.")
        }
        let configuration = TLCConfiguration(specificationName: _behaviorSpecificationName, assumptionsOnly: _assumptionsOnly,
            declarations: declarations, checkDeadlock: checkDeadlock,
            intrinsicInvariants: _generatedIntrinsicInvariants,
            invariants: invariants, reachabilityProperties: reachabilityProperties, properties: properties, refinements: refinements,
            symmetry: symmetry, derivedSymmetry: _derivedSymmetry, viewOperators: viewOperators,
            postconditionOperators: postconditionOperators)
        let name = source.name
        // Render the CFG only after nonliteral constants have become module operators.
        let module = FramedModuleBundle(source: source, cfg: nil,
            imports: _generatedImports.map { .init(name: $0.name, tla: $0.source) }, provenance: .compiled(
                identity: .init(value: compilationIdentity),
                ownership: [.init(moduleName: name, owningRoot: name, structuralPath: [])]
                    + _generatedImports.map { .init(moduleName: $0.name, owningRoot: name, structuralPath: $0.structuralPath) },
                dependencies: _generatedDependencies.map {
                    .init(importingModule: $0.importingModule, importedModule: $0.importedModule, structuralPath: $0.structuralPath)
                }))
        try module.bundle.validateDeclaredClosure()
        func configuredPlusCal(_ result: Result<TLAModuleSource, CompilationDiagnostic>) throws
            -> Result<FramedModuleBundle, CompilationDiagnostic> {
            switch result {
            case .failure(let diagnostic): return .failure(diagnostic)
            case .success(let source):
                let authored = FramedModuleBundle(source: source, cfg: nil,
                    imports: module.bundle.imports, provenance: module.bundle.provenance)
                try authored.bundle.validateDeclaredClosure()
                return .success(authored)
            }
        }
        let plusCal = try _generatedPlusCal.map(configuredPlusCal)
        let plusCalProfiles = try _generatedPlusCalProfiles.mapValues(configuredPlusCal)
        try self.init(root: module, configuration: configuration,
            constantValues: _generatedConstants + _generatedParameters.map { .init($0.name, $0.value) },
            parameterNames: Set(_generatedParameters.map(\.name)),
            initialEvaluationFailure: _generatedInitialEvaluationFailure,
            initialEvaluationFailureRecord: _generatedInitialEvaluationFailureRecord,
            actionFailureOperators: _generatedActionFailureOperators,
            orderedActionFailures: _generatedOrderedActionFailures.mapValues { sites in
                sites.map { RenderedActionFailureSite(predicate: $0.predicate, operation: $0.operation, operands: $0.operands) }
            },
            actions: actions, renderedPlusCalModule: plusCal,
            renderedPlusCalProfiles: plusCalProfiles,
            plusCalInitialSelection: _generatedPlusCalInitialSelection,
            fairnessProfileOperators: _generatedFairnessProfileOperators,
            temporalObligations: _generatedTemporalObligations)
    }

    static func renamingModelValues(_ value: TLAValue, names: [String: String]) -> TLAValue {
        guard !names.isEmpty else { return value }
        switch value {
        case .constant(let name): return .constant(names[name] ?? name)
        case .set(let values): return .set(Set(values.map { renamingModelValues($0, names: names) }))
        case .tuple(let values): return .tuple(values.map { renamingModelValues($0, names: names) })
        case .record(let record): return .record(.init(record.fields.map {
            .init($0.name, renamingModelValues($0.value, names: names))
        }))
        case .function(let values): return .function(Dictionary(uniqueKeysWithValues: values.map {
            (renamingModelValues($0.key, names: names), renamingModelValues($0.value, names: names))
        }))
        case .int, .bool, .string: return value
        }
    }

    package func linkingGeneratedRefinement(_ name: String, instance: String, target renderedTarget: Self,
        behavior: ModelBehavior, parameters: [(String, String)], state stateBindings: [(String, String)]) throws -> Self {
        try linkingRefinement(name, instance: instance, target: renderedTarget, behavior: behavior,
            parameters: parameters.map { ($0.0, try .parsed($0.1)) }, state: stateBindings.map { ($0.0, try .parsed($0.1)) })
    }

    func linkingRefinement(_ name: String, instance: String, target renderedTarget: Self, behavior: ModelBehavior,
                           parameters: [(String, TLAExpressionSource)], state stateBindings: [(String, TLAExpressionSource)]) throws -> Self {
        guard !configuration.assumptionsOnly, isTLADeclarationName(name), isTLADeclarationName(instance),
              !checkNames.contains(name), name != instance else {
            throw CompilationDiagnostic(code: .duplicateRefinement, stage: .rendering,
                path: "refinements.\(name)", expected: "distinct formal refinement and instance names",
                actual: "\(instance), \(name)", nextSafeAction: "Use distinct formal names for the refinement and its model instance.")
        }
        let state = try stateBindings.map { ($0.0, try $0.1.refinementOperand()) }
        var bindings = parameters
        // INSTANCE substitutions are authored mathematical TLA expressions, including integer literals.
        let target = try renderedTarget.refinementModule.checkingView().bundle
        guard case .compiled(let targetIdentity, let targetOwnership, let targetDependencies) = target.provenance else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                path: "refinements.\(name).abstract", expected: "a generated compiled abstract model",
                actual: "external formal input", nextSafeAction: "Use a generated model as the refinement target.")
        }
        let boundNames = Set((parameters + state).map { $0.0 })
        guard boundNames.count == parameters.count + state.count else {
            throw CompilationDiagnostic(code: .duplicateRefinementMapping, stage: .rendering,
                path: "refinements.\(name).mappings", expected: "one binding per target",
                actual: "duplicate target", nextSafeAction: "Supply each mapped target once.")
        }
        let abstractConstants = renderedTarget.constantValues.filter { !boundNames.contains($0.name) }
        var rootConstants = constantValues
        var declarations = configuration.declarations
        var constantNames: [String] = []
        var occupiedSources = configurationNamespaceSources + refinementModule.bundle.files.map(\.tla)
            + configurationDefinitionNames.sorted() + rootConstants.map(\.name)
        // shortcut: module-operator replacements still need separate import forwarding.
        for constant in abstractConstants {
            let symbol: String
            // Equality in one configuration cannot make a parameter a closed constant.
            if let existing = rootConstants.first(where: {
                !parameterNames.contains($0.name) && $0.value == constant.value
            }) {
                symbol = existing.name
            } else {
                var fresh = constant.name
                while fresh == name || occupiedSources.contains(where: { $0.contains(fresh) }) { fresh += "_" }
                symbol = fresh
                declarations.append(.constant(symbol, constant.value))
                occupiedSources.append(contentsOf: [symbol, constant.value.description])
                rootConstants.append(.init(symbol, constant.value))
                constantNames.append(symbol)
            }
            bindings.append((constant.name, try .reference(symbol)))
        }
        let targetVariables = renderedTarget.refinementModule.source.variableNames
        let selected = TLCConfiguration(behavior: configuration.behavior,
            specificationName: configuration.specificationName, assumptionsOnly: configuration.assumptionsOnly,
            declarations: declarations, checkDeadlock: configuration.checkDeadlock,
            intrinsicInvariants: configuration.intrinsicInvariants,
            invariants: configuration.invariants, reachabilityProperties: configuration.reachabilityProperties,
            properties: configuration.properties, refinements: configuration.refinements + [name],
            initialAndNextRefinements: behavior == .initialAndNext
                ? configuration.initialAndNextRefinements.union([name]) : configuration.initialAndNextRefinements,
            symmetry: configuration.symmetry, derivedSymmetry: configuration.derivedSymmetry,
            viewOperators: configuration.viewOperators, view: configuration.view,
            postconditionOperators: configuration.postconditionOperators,
            postcondition: configuration.postcondition)
        let substitutions = try (state + bindings.map { ($0.0, try $0.1.refinementOperand()) }).sorted { $0.0 < $1.0 }
        var linkedInstance = instance
        var declaration = try TLAModuleSource.Section.instance(linkedInstance, of: target.root.name, bindings: substitutions)
        while linkedInstance == name || (occupiedSources.contains(where: { $0.contains(linkedInstance) })
            && !refinementModule.source.containsInstance(declaration)) {
            linkedInstance += "_"
            declaration = try .instance(linkedInstance, of: target.root.name, bindings: substitutions)
        }
        var additions: [TLAModuleSource.Section] = []
        if !constantNames.isEmpty { additions.append(TLAModuleSource.nameSection(.constants, constantNames.sorted())) }
        if !refinementModule.source.containsInstance(declaration) { additions.append(declaration) }
        if behavior == .specification {
            additions.append(try declaration.forwarding(renderedTarget.configuration.specificationName, as: name, through: linkedInstance))
        } else {
            additions.append(try declaration.initialAndNextRefinement(name, through: linkedInstance,
                targetVariables: targetVariables, bindings: Dictionary(uniqueKeysWithValues: state)))
        }
        let definitions = additions.map { $0.text + "\n" }.joined()
        func linked(_ original: FramedModuleBundle) throws -> FramedModuleBundle {
            let viewed = try original.checkingView()
            let source = viewed.bundle
            guard case .compiled(let rootIdentity, let rootOwnership, let rootDependencies) = source.provenance else {
                throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                    path: "refinements.\(name).source", expected: "a complete generated concrete module",
                    actual: "an incomplete or external module", nextSafeAction: "Render the generated concrete model first.")
            }
            var imports = source.imports
            for file in [target.root] + target.imports {
                if let existing = imports.first(where: { $0.name == file.name }) {
                    // ponytail: distinct sources with one module name need compiler-assigned import namespaces.
                    guard existing.tla == file.tla else { throw TLAModuleBundleIntegrityError.duplicateModule(file.name) }
                } else {
                    imports.append(.init(name: file.name, tla: file.tla))
                }
            }
            let identityInput = rootIdentity.value + ":" + targetIdentity.value + ":" + definitions
            let identity = CompilationIdentity(value: SHA256.hash(data: Data(identityInput.utf8))
                .map { String(format: "%02x", $0) }.joined())
            let path = [linkedInstance]
            let ownership = rootOwnership + targetOwnership.map {
                TLAModuleBundle.OwnershipEntry(moduleName: $0.moduleName,
                    owningRoot: source.root.name, structuralPath: path + $0.structuralPath)
            }.filter { !rootOwnership.contains($0) }
            let linkedDependencies = [TLAModuleBundle.ModuleDependency(
                importingModule: source.root.name, importedModule: target.root.name, structuralPath: path)]
                + targetDependencies.map {
                    TLAModuleBundle.ModuleDependency(importingModule: $0.importingModule, importedModule: $0.importedModule,
                        structuralPath: path + $0.structuralPath)
                }
            let dependencies = rootDependencies + linkedDependencies.filter { !rootDependencies.contains($0) }
            let module = FramedModuleBundle(source: viewed.source.appending(sections: additions),
                cfg: nil, imports: imports,
                provenance: .compiled(identity: identity, ownership: ownership, dependencies: dependencies))
            try module.bundle.validateDeclaredClosure()
            return module
        }
        func linkedResult(_ result: Result<FramedModuleBundle, CompilationDiagnostic>) throws
            -> Result<FramedModuleBundle, CompilationDiagnostic> {
            switch result {
            case .success(let bundle):
                return .success(try linked(bundle))
            case .failure(let diagnostic): return .failure(diagnostic)
            }
        }
        let template = try linked(refinementModule)
        return try Self(root: linked(root), configuration: selected, constantValues: rootConstants,
            parameterNames: parameterNames,
            configurationNamespaceSources: configurationNamespaceSources,
            configurationDefinitionNames: configurationDefinitionNames,
            configurationModelValueSymbols: configurationModelValueSymbols,
            refinementModule: template,
            initialEvaluationFailure: initialEvaluationFailure,
            initialEvaluationFailureRecord: initialEvaluationFailureRecord, actionFailureOperators: actionFailureOperators,
            orderedActionFailures: orderedActionFailures, actions: actions,
            renderedPlusCalModule: renderedPlusCalModule.map(linkedResult),
            renderedPlusCalProfiles: renderedPlusCalProfiles.mapValues(linkedResult),
            plusCalInitialSelection: plusCalInitialSelection,
            fairnessProfileOperators: fairnessProfileOperators, temporalObligations: temporalObligations)
    }

    public func tlaBundle(
        symmetryReduction: SymmetryReduction
    ) throws -> TLAModuleBundle {
        let usesSymmetryReduction = try configuration.usesSupportedSymmetryReduction(symmetryReduction)
        return TLAModuleBundle(
            root: .init(
                name: tlaBundle.root.name,
                tla: tlaBundle.root.tla,
                cfg: try configuration.render(usesSymmetryReduction: usesSymmetryReduction)
            ),
            imports: tlaBundle.imports,
            provenance: tlaBundle.provenance
        )
    }

    public var invariantNames: Set<String> { Set(configuration.invariants) }
    public var intrinsicInvariantNames: Set<String> { Set(configuration.intrinsicInvariants) }
    public var reachabilityNames: Set<String> { Set(configuration.reachabilityProperties) }
    public var temporalNames: Set<String> { Set(configuration.properties) }
    public var refinementNames: Set<String> { Set(configuration.refinements) }
    public var checkNames: Set<String> { Set(configuration.invariants + configuration.reachabilityProperties + configuration.properties + configuration.refinements) }
    public var checksDeadlock: Bool { configuration.checkDeadlock }
    public var postconditionName: String? { configuration.postcondition }
    public var isAssumptionsOnly: Bool { configuration.assumptionsOnly }
    public var behavior: ModelBehavior { configuration.behavior }

    private func publicActionCheck(_ contract: FormalPublicActionContract, index: Int) throws -> RenderedPublicActionCheck {
        guard initialEvaluationFailure == nil else {
            throw FormalPublicActionContract.unsupported(contract.name, "initializer failures require a selected-start failure check")
        }
        let call = contract.action
        guard actions.contains(where: { $0.emittedBaseName == call.name && $0.arguments == call.arguments }),
              case .compiled(let identity, let ownership, let dependencies) = tlaBundle.provenance else {
            throw FormalPublicActionContract.unsupported(contract.name, "no configured formal action for \(call)")
        }
        var values = configurationModelValueSymbols
        for constant in constantValues.sorted(by: { $0.name < $1.name }) {
            if case .constant(let symbol) = constant.value, values[symbol] == nil { values[symbol] = constant.name }
        }
        let arguments = call.arguments.map { Self.renamingModelValues($0, names: values) }
        let action = formalActionCall(named: call.name, arguments: arguments)
        let failure = actionFailureOperators[call.name].map { formalActionCall(named: $0, arguments: arguments) } ?? "FALSE"
        let usesConfiguredInt64 = tlaBundle.usesConfiguredInt64
        func matches(_ state: TLAStateProjection) -> String {
            state.entries.map { entry in
                let value: String
                if usesConfiguredInt64, case .int(let integer) = entry.value {
                    value = ConfiguredInt64.literal(integer)
                } else {
                    value = Self.renamingModelValues(entry.value, names: values).description
                }
                return "\(entry.token) = \(value)"
            }.reduce("TRUE") { "\($0) /\\ \($1)" }
        }
        let base = tlaBundle.root.name
        var prefix = base + "__Expect\(index)"
        while tlaBundle.files.contains(where: { $0.name == prefix || $0.tla.contains(prefix) }) { prefix += "_" }
        let phase = prefix + "Sent"
        let invariant = prefix + "Outcome"
        let cardinality = prefix + "Cardinality"
        let expected = contract.target.map(matches) ?? "FALSE"
        // The phase separates even a genuine self-loop from its start. With an enabled
        // dispatch at every start, two distinct full states imply exactly one of each.
        let observation: String
        let overflowDeclaration: [String]
        if contract.overflow != nil, actionFailureOperators[call.name] == nil, orderedActionFailures[call.name]?.isEmpty == true {
            observation = "FALSE"
            overflowDeclaration = []
        } else if let overflow = contract.overflow {
            guard actionFailureOperators[call.name] != nil,
                  let sites = orderedActionFailures[call.name], !sites.isEmpty else {
                throw FormalPublicActionContract.unsupported(contract.name, "no ordered emitted overflow evidence for \(call)")
            }
            let operands = overflow.operands.map {
                usesConfiguredInt64 ? ConfiguredInt64.literal($0) : TLAValue.int($0).description
            }
            let tuple = "<<\(operands.joined(separator: ", "))>>"
            let firstFailureMatch = sites.reversed().reduce("FALSE") { later, site in
                let condition = formalActionCall(named: site.predicate, arguments: arguments)
                let matches: String
                if site.operation == overflow.operation.rawValue, let operands = site.operands {
                    matches = "\(formalActionCall(named: operands, arguments: arguments)) = \(tuple)"
                } else {
                    matches = "FALSE"
                }
                return "(IF \(condition) THEN \(matches) ELSE \(later))"
            }
            let match = prefix + "MatchesOverflow"
            overflowDeclaration = ["\(match) == \(firstFailureMatch)"]
            // Check the emitted action independently of its failure report.
            observation = "IF \(failure) THEN (\(match) /\\ ~ENABLED (\(action))) ELSE FALSE"
        } else {
            let initialCheck = contract.target == nil ? "TRUE" : "ENABLED (\(action))"
            observation = "~(\(failure)) /\\ \(initialCheck)"
            overflowDeclaration = []
        }
        let source = TLAModuleSource(name: prefix,
            headerComments: usesConfiguredInt64 ? [ConfiguredInt64.declaration] : [], extends: [base, "TLC"],
            body: ["VARIABLE \(phase)", "\(prefix)Init == (\(matches(contract.start))) /\\ Init /\\ \(phase) = FALSE"]
                + overflowDeclaration + [
                "\(prefix)Next == ~\(phase) /\\ \(action) /\\ \(phase)' = TRUE",
                "\(invariant) == IF \(phase) THEN (\(expected)) ELSE (\(observation))",
                "\(cardinality) == TLCGet(\"stats\").distinct = \(contract.target == nil ? 1 : 2)"])
        let cfg = try TLCConfiguration(start: .initialAndNext(initial: prefix + "Init", next: prefix + "Next"),
            declarations: configuration.declarations.filter(\.bindsConstant), checkDeadlock: false,
            invariants: [invariant], properties: [], symmetry: [], postcondition: cardinality)
            .render(usesSymmetryReduction: false)
        let bundle = TLAModuleBundle(root: .init(name: prefix, tla: source.text, cfg: cfg),
            imports: tlaBundle.files.map { .init(name: $0.name, tla: $0.tla) },
            provenance: .compiled(identity: identity,
                ownership: ownership + [.init(moduleName: prefix, owningRoot: prefix, structuralPath: [])],
                dependencies: dependencies + [.init(importingModule: prefix, importedModule: base, structuralPath: [])]))
        try bundle.validateDeclaredClosure()
        return .init(name: contract.name, bundle: bundle, invariant: invariant, postcondition: cardinality)
    }

    /// A zero-state TLC input for checking initial evaluation failure before graph exploration.
    public func initialEvaluationFailureBundle(capturingRecord: Bool = false) throws -> TLAModuleBundle? {
        guard let initialEvaluationFailure else { return nil }
        guard !capturingRecord || initialEvaluationFailureRecord != nil else { return nil }
        let base = tlaBundle.root.name
        var name = base + "__InitialFailureCheck"
        while tlaBundle.files.contains(where: { $0.name == name }) { name += "_" }
        var probeInit = name + "__ProbeInit"
        while tlaBundle.files.contains(where: { $0.tla.contains(probeInit) }) { probeInit += "_" }
        var probeNext = name + "__ProbeNext"
        while tlaBundle.files.contains(where: { $0.tla.contains(probeNext) }) { probeNext += "_" }
        var probeState = name + "__ProbeState"
        while tlaBundle.files.contains(where: { $0.tla.contains(probeState) }) { probeState += "_" }
        let record = capturingRecord
            ? (initialEvaluationFailureRecord.map { "PrintT(\($0)) /\\ " } ?? "")
            : ""
        let source = TLAModuleSource(name: name, extends: [base] + (capturingRecord ? ["TLC"] : []), body: [
            "VARIABLE \(probeState)",
            "ASSUME \(record)~\(initialEvaluationFailure)",
            "\(probeInit) == FALSE /\\ Init /\\ \(probeState) = 0",
            "\(probeNext) == FALSE /\\ \(probeState)' = \(probeState)"])
        let check = try TLCConfiguration(start: .initialAndNext(initial: probeInit, next: probeNext),
            declarations: configuration.declarations.filter(\.bindsConstant), checkDeadlock: false,
            invariants: [], properties: [], symmetry: []).render(usesSymmetryReduction: false)
        guard case .compiled(let identity, let ownership, let dependencies) = tlaBundle.provenance else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                path: "initial evaluation failure", expected: "compiled TLA+ provenance",
                actual: "external TLA+ provenance", nextSafeAction: "Render the compiled model first.")
        }
        let bundle = TLAModuleBundle(root: .init(name: name, tla: source.text, cfg: check),
            imports: tlaBundle.files.map { .init(name: $0.name, tla: $0.tla) },
            provenance: .compiled(identity: identity,
                ownership: ownership + [.init(moduleName: name, owningRoot: name, structuralPath: [])],
                dependencies: dependencies + [.init(importingModule: name, importedModule: base,
                    structuralPath: [])]))
        try bundle.validateDeclaredClosure()
        return bundle
    }

    public func temporalObligationBundles(checking name: String) throws -> [TLAModuleBundle]? {
        _ = try configuration.selecting([name], checkDeadlock: false)
        guard let obligations = temporalObligations[name], !obligations.isEmpty else { return nil }
        var prefix = "__SwiftTLAObligation"
        while tlaBundle.files.contains(where: { $0.tla.contains(prefix) }) { prefix += "_" }
        let behaviorName = prefix + "Behavior"
        let propertyName = prefix + "Property"
        let behavior = configuration.behavior == .specification ? configuration.specificationName : "Init"
        let cfg = try TLCConfiguration(
            start: configuration.behavior == .specification
                ? .specification(behaviorName) : .initialAndNext(initial: behaviorName, next: "Next"),
            declarations: configuration.declarations, checkDeadlock: false,
            invariants: [], properties: [propertyName], symmetry: []).render(usesSymmetryReduction: false)
        return try obligations.map { obligation in
            let selected = try TLAExpressionSource.reference(behavior).infix(.and, try obligation.conditionSource.parenthesized())
            let source = try root.source.appending(sections: [
                .definition(behaviorName, body: selected),
                .definition(propertyName, body: obligation.propertySource), .blank])
            return FramedModuleBundle(source: source,
                cfg: cfg, imports: tlaBundle.imports, provenance: tlaBundle.provenance).bundle
        }
    }

    /// Converts model-owned check identities at the formal export boundary.
    public func selectingChecks<Property: Hashable & Sendable>(_ checks: ModelChecks<Property>, formalPropertyNames: [Property: String],
        behavior: ModelBehavior? = nil, symmetry: String? = nil, fairnessProfile: String? = nil,
        view: String? = nil, postcondition: String? = nil, publicActions: [FormalPublicActionContract] = []) throws -> Self {
        let names = try Set(checks.properties.map { property in
            guard let name = formalPropertyNames[property] else {
                throw CompilationDiagnostic(code: .unknownReference, stage: .rendering, path: "check selection",
                    expected: "a formal name for each selected property", actual: "missing property projection",
                    nextSafeAction: "Use the generated model's formal property names.")
            }
            return name
        })
        guard names.count == checks.properties.count else {
            throw CompilationDiagnostic(code: .unknownReference, stage: .rendering, path: "check selection",
                expected: "distinct formal names for selected properties", actual: "duplicate property projection",
                nextSafeAction: "Use the generated model's formal property names.")
        }
        let profileOperator: String?
        if let fairnessProfile {
            guard (behavior ?? configuration.behavior) == .specification,
                  let operatorName = fairnessProfileOperators[fairnessProfile] else {
                throw CompilationDiagnostic(code: .unsupportedFairnessProfile, stage: .rendering,
                    path: "fairnessProfile", expected: "a declared profile selected with specification behavior",
                    actual: fairnessProfile, nextSafeAction: "Select a profile declared by this model.")
            }
            profileOperator = operatorName
        } else {
            profileOperator = nil
        }
        let selected = try configuration.selecting(names, checkDeadlock: checks.checkDeadlock,
                behavior: behavior, specificationName: profileOperator)
            .selectingSymmetry(symmetry).selectingView(view).selectingPostcondition(postcondition)
        func bundle(_ original: FramedModuleBundle, using configuration: TLCConfiguration) throws -> FramedModuleBundle {
            original.configured(try configuration.render(usesSymmetryReduction: !configuration.symmetry.isEmpty))
        }
        func selectedBundle(_ original: Result<FramedModuleBundle, CompilationDiagnostic>,
                            using configuration: TLCConfiguration) throws -> Result<FramedModuleBundle, CompilationDiagnostic> {
            switch original {
            case .success(let value): return .success(try bundle(value, using: configuration))
            case .failure: return original
            }
        }
        let selectedPlusCal: Result<FramedModuleBundle, CompilationDiagnostic>?
        let plusCalConfiguration = try Self.selectingPlusCalChecks(names, checkDeadlock: checks.checkDeadlock,
            configuration: selected, profileOperators: fairnessProfileOperators, initialSelection: plusCalInitialSelection)
        if let fairnessProfile {
            if let profile = renderedPlusCalProfiles[fairnessProfile] {
                selectedPlusCal = try selectedBundle(profile, using: plusCalConfiguration)
            } else if renderedPlusCalModule != nil {
                selectedPlusCal = .failure(.init(code: .unsupportedFairnessProfile, stage: .rendering,
                    path: "plusCal.fairnessProfile", expected: "a compiled profile-specific PlusCal bundle",
                    actual: fairnessProfile, nextSafeAction: "Export through the generated model's typed configuration."))
            } else {
                selectedPlusCal = nil
            }
        } else {
            selectedPlusCal = try renderedPlusCalModule.map { try selectedBundle($0, using: plusCalConfiguration) }
        }
        var result = try Self(root: bundle(root, using: selected), configuration: selected,
            constantValues: constantValues, parameterNames: parameterNames,
            configurationNamespaceSources: configurationNamespaceSources,
            configurationDefinitionNames: configurationDefinitionNames,
            configurationModelValueSymbols: configurationModelValueSymbols,
            refinementModule: refinementModule,
            initialEvaluationFailure: initialEvaluationFailure,
            initialEvaluationFailureRecord: initialEvaluationFailureRecord, actionFailureOperators: actionFailureOperators,
            orderedActionFailures: orderedActionFailures, actions: actions,
            renderedPlusCalModule: selectedPlusCal,
            renderedPlusCalProfiles: renderedPlusCalProfiles,
            plusCalInitialSelection: plusCalInitialSelection,
            fairnessProfileOperators: fairnessProfileOperators,
            temporalObligations: temporalObligations.filter { names.contains($0.key) })
        result.publicActionChecks = try publicActions.enumerated().map { try result.publicActionCheck($0.element, index: $0.offset) }
        return result
    }

    /// Selects declared checks for an independent validation pass without rendering the model again.
    /// Symmetry defaults to disabled so the pass retains the complete, unreduced graph.
    public func tlaBundle(checking checks: Set<String>, checkDeadlock: Bool,
        symmetryReduction: SymmetryReduction = .disabled, behavior: ModelBehavior? = nil,
        postcondition: String? = nil) throws -> TLAModuleBundle {
        let selected = try configuration.selecting(checks, checkDeadlock: checkDeadlock, behavior: behavior)
            .selectingPostcondition(postcondition)
        let usesSymmetryReduction = try selected.usesSupportedSymmetryReduction(symmetryReduction)
        return TLAModuleBundle(
            root: .init(name: tlaBundle.root.name, tla: tlaBundle.root.tla,
                cfg: try selected.render(usesSymmetryReduction: usesSymmetryReduction)),
            imports: tlaBundle.imports, provenance: tlaBundle.provenance
        )
    }

    /// Select only checks declared by this rendered model, retaining their
    /// resolved formal names and TLC check kinds.
    public func checkSelection(checking names: Set<String>, checkDeadlock: Bool) throws -> RenderedCheckSelection {
        RenderedCheckSelection(configuration: try configuration.selecting(names, checkDeadlock: checkDeadlock))
    }

    /// Returns the source-faithful PlusCal bundle produced by rendering.
    public func plusCalBundle() throws -> TLAModuleBundle {
        guard let renderedPlusCalModule else {
            throw CompilationDiagnostic(
                code: .invalidAuthoredPlusCalPlan,
                stage: .rendering,
                path: "TLASpec.sourceAlgorithms",
                expected: "a model with an exportable PlusCal algorithm",
                actual: "no authored PlusCal module in this compilation",
                nextSafeAction: "Use the TLA+ bundle for this model. To export PlusCal, compile a struct model with a supported @Process method."
            )
        }
        return try renderedPlusCalModule.get().bundle
    }

    /// Selects checks on the already selected PlusCal behavior for an unreduced comparison.
    package func plusCalBundle(checking checks: Set<String>, checkDeadlock: Bool) throws -> TLAModuleBundle {
        let selected = try Self.selectingPlusCalChecks(checks, checkDeadlock: checkDeadlock,
            configuration: configuration, profileOperators: fairnessProfileOperators, initialSelection: plusCalInitialSelection)
        return try plusCalBundle().replacingConfiguration(selected.render(usesSymmetryReduction: false))
    }

    private static func selectingPlusCalChecks(
        _ checks: Set<String>, checkDeadlock: Bool,
        configuration: TLCConfiguration, profileOperators: [String: String],
        initialSelection: PlusCalInitialSelectionNames?) throws -> TLCConfiguration {
        let profileName = profileOperators.values.contains(configuration.specificationName) ? "Spec" : nil
        return try configuration.selecting(checks, checkDeadlock: checkDeadlock,
            specificationName: initialSelection?.specification ?? profileName, initialName: initialSelection?.initial)
    }
}

/// A rendered module bundle whose root keeps its frame, so definitions known only after rendering are written by
/// the frame rather than spliced into the text.
struct FramedModuleBundle: Sendable {
    let source: TLAModuleSource
    private(set) var bundle: TLAModuleBundle

    init(source: TLAModuleSource, cfg: String?, imports: [TLAModuleFile], provenance: TLAModuleBundle.Provenance) {
        self.source = source
        bundle = TLAModuleBundle(root: .init(name: source.name, tla: source.text, cfg: cfg),
            imports: imports, provenance: provenance)
    }

    func appending(_ definitions: [String], cfg: String) throws -> Self {
        .init(source: try source.appending(definitions), cfg: cfg, imports: bundle.imports, provenance: bundle.provenance)
    }

    func configured(_ cfg: String) -> Self {
        var result = self
        result.bundle = TLAModuleBundle(root: .init(name: bundle.root.name, tla: bundle.root.tla, cfg: cfg),
            imports: bundle.imports, provenance: bundle.provenance)
        return result
    }

    /// The module with its configured Int64 operations read as mathematical integers.
    func checkingView() throws -> Self {
        let view = try source.checkingView()
        guard view != source else { return self }
        return .init(source: view, cfg: bundle.root.cfg, imports: bundle.imports, provenance: bundle.provenance)
    }
}
