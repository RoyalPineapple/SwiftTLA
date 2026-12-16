import SwiftTLA

extension TLASpec {
  package var enclosingIntRoots: Set<String> {
    Set(variables.lazy.filter {
      $0.origin == .source && ($0.resolvedValueType == .int || ($0.resolvedValueType == nil && $0.generatedSwiftType == "Int"))
    }.map(\.name))
  }

  func loweredSourceModel() throws -> TLASpec {
    if let diagnostic = diagnostics.first { throw diagnostic }
    guard sourceAlgorithms.count <= 1 else {
      throw CompilationDiagnostic(
        code: .duplicateAlgorithm,
        stage: .validation,
        path: "algorithms",
        expected: "one process definition per model",
        actual: "\(sourceAlgorithms.count) lowered algorithm declarations",
        nextSafeAction: "Use one @Process method on the model struct."
      )
    }
    try validateAlgorithmPlacements()
    // A procedure that no step calls is accepted and not compiled, the same as a definition nothing uses.
    // It is still validated as written.
    if algorithmPhase == .source {
      for algorithm in sourceAlgorithms { try algorithm.requireValid() }
    }
    let sourceAlgorithms = sourceAlgorithms.map { $0.droppingUncalledProcedures() }
    var variables = variables
    var actions = actions
    var invariants = invariants
    var reachabilityProperties = reachabilityProperties
    var temporalProperties = temporalProperties
    var fairness = fairness
    var constraints = constraints
    var actionConstraints = actionConstraints
    var formalOperatorDefinitions = formalOperatorDefinitions
    var authoredPlusCalAlgorithmPlan = authoredPlusCalAlgorithmPlan
    var orderedIntActionNames = orderedIntActionNames

    if observesTransitionEffects {
      guard sourceAlgorithms.isEmpty, actions.isEmpty else {
        throw CompilationDiagnostic(code: .invalidAlgorithm, stage: .validation, path: "effects",
          expected: "independent actions", actual: "other action owners",
          nextSafeAction: "Declare effectful transitions with @Action methods.")
      }
      variables.append(.init(name: TransitionEffectOperand.root, initialization: .expression(TransitionEffectOperand.empty),
        tlaName: "requestedEffects", origin: .compiler))
    }
    let independentStart = actions.endIndex
    for sourceStep in sourceAtomicSteps {
      let step: AtomicStep
      if observesTransitionEffects {
        let reset = AlgorithmStatementModel.set(target: .root(TransitionEffectOperand.root), value: TransitionEffectOperand.empty)
        step = AtomicStep(model: .init(label: sourceStep.model.label,
          statements: [reset] + sourceStep.model.statements), bindings: sourceStep.bindings)
      } else {
        step = sourceStep
      }
      let lowered = try AlgorithmLowerer.lowerAtomicStep(step, avoiding: Set(variables.map(\.name)))
      actions.append(.init(name: step.model.label.name, body: lowered.action, bindings: step.bindings,
        isTermination: false, displacedAssignmentTargets: lowered.displacedAssignmentTargets))
      invariants += lowered.assertions.enumerated().map {
        NamedStatePredicate(name: CompilerAssertionName.step(label: step.model.label.name, ordinal: $0.offset),
          body: step.bindings.reversed().reduce($0.element) { body, binding in
            .forAll(binding.domain, binding.name, body)
          })
      }
    }

    let independentSteps = independentStart..<actions.endIndex

    if algorithmPhase == .source {
      for algorithm in sourceAlgorithms {
        try algorithm.requireValid()
        let enclosingStateNames = Set(variables.map(\.name))
        let resolved = algorithm.model.resolvingAtomicSteps(
          enclosingStateNames: enclosingStateNames, enclosingIntRoots: enclosingIntRoots)
        let authoredPlusCalPlan = AuthoredPlusCalAlgorithmPlan(resolved, enclosingVariables: variables)
        var lowered = try AlgorithmLowerer.lower(
          resolved,
          processNames: authoredPlusCalPlan.processNames,
          enclosingStateNames: enclosingStateNames,
          formalOperatorDefinitions: formalOperatorDefinitions,
          enumerateInitialControl: !initialInvariantSelections.isEmpty
        )
        if !variables.isEmpty, algorithm.model.processes.isEmpty, algorithm.model.procedures.isEmpty {
          let completeVariables = variables + lowered.variables
          lowered.actions = try lowered.actions.map { try $0.completingFrame(variables: completeVariables) }
        }
        orderedIntActionNames.formUnion(algorithm.model.orderedIntActionNames(
          enclosingIntRoots: enclosingIntRoots, enumerateInitialControl: !initialInvariantSelections.isEmpty))
        authoredPlusCalAlgorithmPlan = authoredPlusCalPlan
        variables += lowered.variables
        actions += lowered.actions
        invariants += lowered.invariants
        reachabilityProperties += lowered.reachabilityProperties
        temporalProperties += lowered.temporalProperties
        fairness += lowered.fairness
        formalOperatorDefinitions += algorithm.model.formalOperatorDefinitions
        constraints += lowered.constraints
        actionConstraints += lowered.actionConstraints
      }
    }

    actions = try actions.enumerated().map { index, action in
      try action.completingFrame(variables: variables, preservingStraightLineDisplacements:
        sourceAlgorithms.isEmpty && !observesTransitionEffects && independentSteps.contains(index))
    }

    for action in actions {
      try ActionNormalization.verifyComplete(action.body, variables: variables,
        at: "actions.\(action.name).body")
    }

    var lowered = TLASpec(
      name: name,
      variables: variables,
      constants: constants,
      formalParameters: formalParameters,
      actions: actions,
      invariants: invariants,
      reachabilityProperties: reachabilityProperties,
      temporalProperties: temporalProperties,
      fairness: fairness,
      assumptions: assumptions,
      checkDeadlock: checkDeadlock,
      extendsModules: extendsModules,
      constraints: constraints,
      recursiveFuncs: recursiveFuncs,
      formalOperatorDefinitions: formalOperatorDefinitions,
      imports: imports,
      importConfigurations: importConfigurations,
      moduleInstances: moduleInstances,
      refinements: refinements,
      symmetrySets: symmetrySets,
      sourceAlgorithms: sourceAlgorithms
    )
    lowered.authoredPlusCalAlgorithmPlan = authoredPlusCalAlgorithmPlan
    lowered.actionConstraints = actionConstraints
    lowered.parameters = parameters
    lowered.checkingRegisters = checkingRegisters
    lowered.publicActionDeclarations = publicActionDeclarations
    lowered.stateViews = stateViews
    lowered.namedPostconditions = namedPostconditions
    lowered.validationScenarios = validationScenarios
    lowered.generatedModelInstances = generatedModelInstances
    lowered.generatedRefinements = generatedRefinements
    lowered.fairnessProfiles = fairnessProfiles
    lowered.initialInvariantSelections = initialInvariantSelections
    lowered.algorithmPhase = .lowered
    lowered.orderedIntActionNames = orderedIntActionNames
    lowered.preferredStart = preferredStart
    return lowered
  }

  private func validateAlgorithmPlacements() throws {
    for algorithm in sourceAlgorithms {
      try AlgorithmPlacementValidator.validate(algorithm.model)
    }
  }

  func validateAuthoredProperties(algorithm: CompiledAuthoredPlusCalAlgorithmPlan?, layout: DeclTable) throws {
    guard sourceAlgorithms.count == 1, let plusCalAlgorithm = algorithm else { return }
    let sourceProperties = plusCalAlgorithm.properties
    let sourcePropertyIDs = Set(sourceProperties.map(\.id))
    let topLevelPropertyNames = (layout.stateProperties + layout.temporalProperties)
      .filter { !sourcePropertyIDs.contains($0.id)
        && !plusCalAlgorithm.translatorOwnedPropertyNames.contains($0.declaration.name) }
      .map { $0.declaration.name }
    let sourcePropertyNames = sourceProperties.map(\.declaration.name)
    let loweredPropertyNames = invariants.map(\.name) + reachabilityProperties.map(\.name) + temporalProperties.map(\.name)
    guard Set(sourcePropertyNames).count == sourcePropertyNames.count,
          Set(topLevelPropertyNames).count == topLevelPropertyNames.count,
          Set(loweredPropertyNames).count == loweredPropertyNames.count,
          Set(sourcePropertyNames + topLevelPropertyNames)
            .union(plusCalAlgorithm.translatorOwnedPropertyNames) == Set(loweredPropertyNames)
    else {
        throw CompilationDiagnostic(
          code: .invalidAuthoredPlusCalPlan,
          stage: .lowering,
          path: "TLASpec.properties",
          expected: "one rendered typed property for every lowered property",
          actual: "Algorithm properties \(sourcePropertyNames); top-level typed properties \(topLevelPropertyNames); lowered properties \(loweredPropertyNames)",
          nextSafeAction: "Give each property a unique name and use a supported typed property expression."
        )
    }
  }

}

extension CompiledModuleMetadata {
  func authoredPlusCalModule(
    algorithm plusCalAlgorithm: CompiledAuthoredPlusCalAlgorithmPlan,
    layout: DeclTable, declarations: RenderedModule,
    prelude: [String], define: [String], postTranslation: [String],
    parameterNames: [String] = [], requiredModules: Set<StandardModule> = [],
    fairnessProfile: CompiledFairnessProfile? = nil, initialSelection: PlusCalTranslationSection.InitialSelection? = nil
  ) throws -> AuthoredPlusCalModule {
    let translatorOwnedTermination: PropertyID?
    if let termination = layout.properties.first(where: { $0.formalName == "Termination" }),
       plusCalAlgorithm.translatorDeclaresTermination(layout: layout) {
      guard termination.declaration.kind == .temporalProperty,
            plusCalAlgorithm.translatorOwnedPropertyNames.contains(termination.declaration.name) else {
        throw CompilationDiagnostic(
          code: .duplicateRenderedModuleDefinition, stage: .rendering,
          path: "authoredPlusCal.properties.\(termination.declaration.name)",
          expected: "the translator's standard Termination predicate",
          actual: "a distinct property named Termination",
          nextSafeAction: "Give the property a distinct name, or declare the standard process termination property."
        )
      }
      translatorOwnedTermination = termination.id
    } else {
      translatorOwnedTermination = nil
    }
    let sourcePropertyIDs = plusCalAlgorithm.properties.map(\.id)
    let sourceProperties = Set(sourcePropertyIDs)
    let propertyIDs = sourcePropertyIDs + (layout.stateProperties + layout.temporalProperties)
      .filter { !sourceProperties.contains($0.id) && $0.id != translatorOwnedTermination }
      .map(\.id)
    let renderedProperties = try propertyIDs.map { id in
      guard let definition = declarations.properties[id] else {
        throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering, path: "authoredPlusCal.properties", expected: "a compiled property for identity \(id.ordinal)", actual: "no compiled property", nextSafeAction: "Compile the model again from its current source.")
      }
      return definition
    }
    let postTranslationDeclarations = postTranslation
      + declarations.evaluationFailureDeclarations
      + (declarations.constraint.map { [$0] } ?? [])
      + (declarations.actionConstraint.map { [$0] } ?? [])
      + renderedProperties
      + (try authoredPlusCalSymmetry(layout: layout, parameterNames: parameterNames))
    var metadata = self
    metadata.name = declarations.moduleName
    // Standard modules keep their canonical names; only user imports use the allocation map.
    metadata.imports = imports.map { declarations.moduleNames[$0] ?? $0 }
    let names = constantNames(including: parameterNames)
    let constants = names.isEmpty ? [] : [TLAModuleSource.names(.constants, names)]
    let preludeDeclarations = declarations.localDefinitions + prelude
    // The refinements stay after the translation too, but the translation never uses them.
    let sections = try PlusCalTranslationSection.split(body: declarations.source.bodySections,
      before: constants + preludeDeclarations + declarations.refinements, after: postTranslationDeclarations,
      definitions: declarations.specificationDefinitions,
      selecting: fairnessProfile.map { .init(original: layout.specificationName, profile: $0.operatorName) },
      initialSelection: initialSelection)
    let module = AuthoredPlusCalModule(
      name: metadata.name,
      extendsModules: metadata.authoredPlusCalExtends + requiredModules.map(\.rawValue).sorted().filter { !metadata.authoredPlusCalExtends.contains($0) },
      constants: constants,
      preludeDeclarations: preludeDeclarations,
      algorithm: plusCalAlgorithm,
      defineDeclarations: define,
      postTranslationDeclarations: sections.after,
      refinements: declarations.refinements,
      translation: sections.translation
    )
    return module
  }

  private var authoredPlusCalExtends: [String] {
    let requested = extendsModules.map(\.rawValue)
    let standard = [StandardModule.naturals, .integers, .sequences, .finiteSets].map(\.rawValue)
    let symmetry = symmetrySets.isEmpty ? [] : [StandardModule.tlc.rawValue]
    let imported = imports
    let candidates = requested + standard + symmetry + imported
    var modules: [String] = []
    for module in candidates where !modules.contains(module) {
      modules.append(module)
    }
    return modules
  }

  private func authoredPlusCalSymmetry(layout: DeclTable, parameterNames: [String]) throws -> [String] {
    let names = Dictionary(uniqueKeysWithValues: zip(layout.parameters.map(\.reference), parameterNames))
    return try symmetrySets.map { symmetry in
      guard let permutations = symmetry.domain.renderedPermutations(parameterNames: names) else {
        throw CompilationDiagnostic(code: .unknownReference, stage: .rendering,
          path: "symmetrySets.\(symmetry.variableName)", expected: "a rendered model parameter",
          actual: "a missing parameter", nextSafeAction: "Use a model-owned parameter.")
      }
      return "Symm\(symmetry.variableName) == \(permutations)"
    }
  }
}

/// Declaration identities in each legal PlusCal phase, resolved before rendering.
struct AuthoredPlusCalDeclarationOrder: Sendable {
  enum Reference: Sendable {
    case definition(Int)
    case instance(Int)
  }
  private struct Entry {
    let reference: Reference
    let name: String
    let phase: AuthoredPlusCalDeclarationPhase
    let dependencies: [String]
  }
  let prelude: [Reference]
  let define: [Reference]
  let postTranslation: [Reference]

  init(source: TLASpec) throws {
    let declarations = source.formalOperatorDefinitions.enumerated().map { index, definition in
      Entry(reference: .definition(index), name: definition.name,
            phase: definition.plusCalPhase, dependencies: definition.plusCalDependencies)
    } + source.moduleInstances.enumerated().map { index, instance in
      Entry(reference: .instance(index), name: instance.name,
            phase: instance.plusCalPhase, dependencies: instance.plusCalDependencies)
    }
    let declared = Set(declarations.map(\.name))
    var emitted: Set<String> = []
    func order(_ phase: AuthoredPlusCalDeclarationPhase) throws -> [Reference] {
      var pending = declarations.filter { $0.phase == phase }
      let available = emitted.union(pending.map(\.name))
      for declaration in pending {
        for dependency in declaration.dependencies where !available.contains(dependency) {
          let isLaterPhase = declared.contains(dependency)
          throw CompilationDiagnostic(
            code: .invalidAuthoredPlusCalPlan, stage: .lowering, path: declaration.name,
            expected: "a dependency declared in the same or an earlier PlusCal phase",
            actual: isLaterPhase ? "dependency '\(dependency)' is declared in a later phase" : "no declaration named '\(dependency)'",
            nextSafeAction: "Declare the dependency in the same or an earlier phase, or remove its placement edge."
          )
        }
      }
      var ordered: [Reference] = []
      while let index = pending.firstIndex(where: { $0.dependencies.allSatisfy(emitted.contains) }) {
        let declaration = pending.remove(at: index)
        ordered.append(declaration.reference)
        emitted.insert(declaration.name)
      }
      guard pending.isEmpty else {
        throw CompilationDiagnostic(
          code: .invalidAuthoredPlusCalPlan, stage: .lowering,
          path: pending.map(\.name).joined(separator: ","),
          expected: "an acyclic declaration dependency graph", actual: "cyclic dependencies",
          nextSafeAction: "Break the declaration cycle."
        )
      }
      return ordered
    }
    prelude = try order(.prelude)
    define = try order(.define)
    postTranslation = try order(.postTranslation)
  }
}

package func assignedVars(_ e: ActionExpr) -> Set<ActionTarget> {
  switch e {
  case .assign(let target, _): return [target]
  case .unchanged, .guard_, .authoredGuard, .queueCapacityGuard: return []
  case .and(let a, let b): return assignedVars(a).union(assignedVars(b))
  case .or(let a, let b): return assignedVars(a).union(assignedVars(b))
  case .ifElse(_, let t, let e): return assignedVars(t).union(assignedVars(e))
  case .define(_, _, let b): return assignedVars(b)
  case .existsAction(_, _, let b): return assignedVars(b)
  }
}
