/// Compiler-generated fields for a nested Swift state declaration selected by #spec.
public protocol _AuthoredModelState: Hashable, GeneratedModelFields {
  associatedtype Fields: Sendable
  associatedtype InitialDomains: Sendable
  associatedtype Effects = Never
  static func _fields(in scope: SpecificationScope, initially: InitialDomains) -> Fields
}

extension _AuthoredModelState {
  /// Reads a previously initialized field while defining another field's initial value or domain.
  public static func initial<Value: TLAValueType>(_ field: KeyPath<Self, Value>) -> Expr<Value> {
    guard let identity = fieldIdentities[field] else {
      return Expr(.sourceIssue(.recordField(type: String(reflecting: Self.self))))
    }
    return Expr(.variable(identity.swiftName))
  }
}

extension TLASpec {
  /// Checks typed field initializers emitted by the standalone `#spec` builder.
  @_documentation(visibility: internal)
  public func _checkingOrderedIntInitializers(
    _ expected: [_OrderedIntSourceComponent], fieldTypes: [Any.Type]
  ) -> TLASpec {
    guard fieldTypes.allSatisfy({ $0 == Int.self }) else { return self }
    var checked = self
    guard expected.allSatisfy({ row in
      guard case .variable(let root, let initialization) = row else { return false }
      let fields = variables.filter { $0.name.utf8.elementsEqual(root.utf8) }
      return fields.count == 1 && fields[0].initialization == initialization.normalized
    }) else {
      checked.diagnostics.append(.init(
        message: "The expanded #spec changed an ordered Int initializer.",
        source: name,
        expected: "the authored field initializer, read identities, and operand order",
        actual: "the runtime builder returned different field initialization",
        nextSafeAction: "Report this #spec builder translation failure."
      ))
      return checked
    }
    return checked
  }

  /// Checks the real builder output against the structural witness emitted by `#spec`.
  public func _checkingOrderedIntSource(
    algorithm name: String, components: [_OrderedIntSourceComponent], fieldTypes: [Any.Type] = []
  ) -> TLASpec {
    guard fieldTypes.allSatisfy({ $0 == Int.self }) else { return self }
    var checked = self
    guard sourceAlgorithms.count == 1,
      sourceAlgorithms[0].model.name == name,
      sourceAlgorithms[0].model.matchesOrderedIntSource(components)
    else {
      checked.diagnostics.append(.init(
        message: "The expanded #spec changed an ordered Int algorithm.",
        source: name,
        expected: "the authored initial values, labels, targets, reads, and assignment order",
        actual: "the runtime Algorithm builder produced a different source model",
        nextSafeAction: "Report this #spec builder translation failure."
      ))
      return checked
    }
    checked.sourceSpecDefaultDeadlockWitness = true
    checked.orderedIntSourceComponents = components
    return checked
  }

  public init(
    _ name: String,
    @SpecBuilder _ builder: () -> [SpecComponent]
  ) {
    self.init(name, components: builder())
  }

  public init(
    _ name: String,
    @SpecBuilder scoped builder: (SpecificationScope) -> [SpecComponent]
  ) {
    let scope = SpecificationScope()
    let body = builder(scope)
    let components = scope.declarations + body
    self.init(name, components: components)
    parameters = scope.parameters
    checkingRegisters = scope.checkingRegisters
  }

  public init<Effects: TransitionEffects>(_ name: String, effects: Effects.Type,
    @SpecBuilder scoped builder: (SpecificationScope, Effects) -> [SpecComponent]) {
    let scope = SpecificationScope()
    let body = builder(scope, Effects())
    self.init(name, components: scope.declarations + body)
    parameters = scope.parameters
    checkingRegisters = scope.checkingRegisters
    observesTransitionEffects = true
  }

  private init(_ name: String, components: [SpecComponent]) {
    self.init(name: name, variables: [], actions: [], invariants: [])
    for comp in components {
      if let v = comp as? VarDecl {
        variables.append(
          NamedVar(
            name: v.name, initialization: v.initialization,
            tlaName: v.tlaName, displayLabel: v.displayLabel,
            generatedSwiftType: v.generatedSwiftType, origin: .source))
      } else if let a = comp as? ActionDecl {
        actions.append(NamedAction(
          name: a.name,
          body: a.body,
          bindings: a.bindings
        ))
      } else if let algorithm = comp as? Algorithm {
        validationScenarios += algorithm.validations
        initialInvariantSelections += algorithm.initialSelections.map(\.invariant)
        sourceAlgorithms.append(algorithm)
      } else if let step = comp as? AtomicStep {
        sourceAtomicSteps.append(step)
      } else if let action = comp as? any PublicActionDeclaration {
        register(publicAction: action)
      } else if let view = comp as? StateView {
        stateViews.append(view)
      } else if let scenario = comp as? ValidationDeclaration {
        validationScenarios.append(scenario)
      } else if let profile = comp as? FairnessProfileDecl {
        fairnessProfiles.append(profile)
      } else if let i = comp as? InvDecl {
        invariants.append(NamedStatePredicate(name: i.name, body: i.body, reference: i.reference))
      } else if let initial = comp as? InitialStatesDecl {
        initialInvariantSelections.append(initial.invariant)
      } else if let property = comp as? ReachableDecl {
        reachabilityProperties.append(.init(name: property.name, body: property.body, reference: property.reference))
      } else if let t = comp as? TemporalDecl {
        temporalProperties.append(NamedTemporal(name: t.name, expr: t.expr, bindings: t.bindings, reference: t.reference))
      } else if let f = comp as? FairnessDecl {
        fairness.append(f.condition)
      } else if let c = comp as? ConstantDecl {
        constants.append(c)
      } else if let parameter = comp as? FormalModuleParameter {
        formalParameters.append(parameter)
      } else if let a = comp as? AssumeDecl {
        assumptions.append(.init(a.expr))
      } else if let e = comp as? ExtendsDecl {
        extendsModules.append(contentsOf: e.modules)
      } else if let c = comp as? ConstraintDecl {
        constraints.append(.init(c.body))
      } else if let c = comp as? ActionConstraintDecl {
        actionConstraints.append(.init(c.body))
      } else if let rf = comp as? RecursiveFuncDecl {
        recursiveFuncs.append(rf.funcDef)
      } else if let definition = comp as? FormalOperatorDecl {
        formalOperatorDefinitions.append(definition.definition)
      } else if let imported = comp as? ImportDecl {
        imports.append(imported.module)
        if let configuration = imported.configuration { importConfigurations.append(configuration) }
      } else if let instance = comp as? FormalModuleInstance {
        moduleInstances.append(instance)
      } else if let refinement = comp as? RefinementDecl {
        refinements.append(refinement)
      } else if let instance = comp as? any GeneratedModelInstanceSource {
        generatedModelInstances.append(instance)
      } else if let refinement = comp as? any GeneratedModelRefinementSource {
        generatedRefinements.append(refinement)
      }
    }

    let symmetrySets = components.compactMap { $0 as? SymmetrySetDecl }
      .map { $0.resolved() }

    self.symmetrySets = symmetrySets
    self.extendsModules = canonicalStandardModules(extendsModules)
    self.algorithmPhase = sourceAlgorithms.isEmpty ? .lowered : .source
  }
}

extension TLASpec {
  package var enclosingIntRoots: Set<String> {
    Set(variables.lazy.filter {
      $0.origin == .source && ($0.resolvedValueType == .int || ($0.resolvedValueType == nil && $0.generatedSwiftType == "Int"))
    }.map(\.name))
  }

  func loweredSourceModel(retainingScalarCopyRoutes: Bool = false,
                          retainingSequentialAssignmentTargets: Bool = false,
                          recordAtomicAssignment: ((String, String, ScheduledAtomicAssignment) -> Void)? = nil) throws -> TLASpec {
    if let diagnostic = diagnostics.first { throw diagnostic }
    guard sourceAlgorithms.count <= 1 else {
      throw CompilationDiagnostic(
        code: .duplicateAlgorithm,
        stage: .validation,
        path: "algorithms",
        expected: "one canonical Algorithm declaration",
        actual: "\(sourceAlgorithms.count) Algorithm declarations",
        nextSafeAction: "Combine the declarations into one Algorithm."
      )
    }
    try validateAlgorithmPlacements()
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
    var orderedIntProofActionNames = orderedIntProofActionNames
    var scalarCopyRoutes = scalarCopyRoutes
    var sequentialAssignmentTargets = sequentialAssignmentTargets

    if observesTransitionEffects {
      guard sourceAlgorithms.isEmpty, actions.isEmpty else {
        throw CompilationDiagnostic(code: .invalidAlgorithm, stage: .validation, path: "effects",
          expected: "independent Do transitions", actual: "other action owners",
          nextSafeAction: "Use independent Do transitions in an effectful model.")
      }
      variables.append(.init(name: TransitionEffectOperand.root, initialization: .expression(TransitionEffectOperand.empty),
        tlaName: "requestedEffects", origin: .compiler))
    }
    for sourceStep in sourceAtomicSteps {
      let step: AtomicStep
      if observesTransitionEffects {
        let reset = AlgorithmStatementModel.set(target: .root(TransitionEffectOperand.root), value: TransitionEffectOperand.empty)
        step = AtomicStep(model: .init(label: sourceStep.model.label,
          statements: [reset] + sourceStep.model.statements), bindings: sourceStep.bindings)
      } else {
        step = sourceStep
      }
      let record = recordAtomicAssignment.map { record in
        { (name: String, assignment: ScheduledAtomicAssignment) in record(step.model.label.name, name, assignment) }
      }
      let stateRoots = Set(variables.map(\.name))
      let lowered = try AlgorithmLowerer.lowerAtomicStep(step, avoiding: stateRoots, recordScheduledAssignment: record)
      try StraightLineAssignmentCheck.verify(step, lowered: lowered.action,
        stateRoots: stateRoots)
      actions.append(.init(name: step.model.label.name, body: lowered.action, bindings: step.bindings,
        isTermination: false, displacedAssignmentTargets: lowered.displacedAssignmentTargets))
      invariants += lowered.assertions.enumerated().map {
        NamedStatePredicate(name: "__step_assert_\(step.model.label.name)_\($0.offset)",
          body: step.bindings.reversed().reduce($0.element) { body, binding in
            .forAll(binding.domain, binding.name, body)
          })
      }
    }

    if algorithmPhase == .source {
      for algorithm in sourceAlgorithms {
        try algorithm.requireValid()
        let enclosingStateNames = Set(variables.map(\.name))
        let (resolved, scheduledCopies, scheduledTargets) = algorithm.model.resolvingAtomicSteps(
          retainingScalarCopyRoutes: retainingScalarCopyRoutes && initialInvariantSelections.isEmpty,
          retainingSequentialAssignmentTargets: initialInvariantSelections.isEmpty,
          enclosingStateNames: enclosingStateNames, enclosingIntRoots: enclosingIntRoots)
        let authoredPlusCalPlan = AuthoredPlusCalAlgorithmPlan(resolved, enclosingVariables: variables,
          retainingScheduledSteps: retainingSequentialAssignmentTargets)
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
        if algorithm.model.processes.isEmpty,
           algorithm.model.procedures.isEmpty,
           let sourceStep = algorithm.model.sequentialSteps.first,
           algorithm.model.sequentialSteps.count == 1,
           let condition = sourceStep.loopCondition,
           case .value(.bool(true)) = condition,
           lowered.actions.count == 1,
           !lowered.variables.contains(where: { $0.origin == .programCounter }) {
          try StraightLineAssignmentCheck.verify(AtomicStep(model: sourceStep),
            lowered: lowered.actions[0].body, stateRoots: enclosingStateNames.union(lowered.variables.map(\.name)))
        }
        if algorithm.model.processes.isEmpty, algorithm.model.procedures.isEmpty {
          let verified = try StraightLineAssignmentCheck.verifySequential(
            algorithm.model, scheduledCopies: scheduledCopies, lowered: lowered,
            enclosingStateNames: enclosingStateNames, enclosingIntRoots: enclosingIntRoots,
            enumerateInitialControl: !initialInvariantSelections.isEmpty,
            scheduledTargets: retainingSequentialAssignmentTargets ? scheduledTargets : nil)
          orderedIntProofActionNames.formUnion(verified.actionNames)
          scalarCopyRoutes = verified.scalarCopies
          sequentialAssignmentTargets = retainingSequentialAssignmentTargets
            ? scheduledTargets : scheduledTargets.filter { verified.actionNames.contains($0.key) }
        }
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

    actions = try actions.map { try $0.completingFrame(variables: variables) }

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
    lowered.validationScenarios = validationScenarios
    lowered.generatedModelInstances = generatedModelInstances
    lowered.generatedRefinements = generatedRefinements
    lowered.fairnessProfiles = fairnessProfiles
    lowered.initialInvariantSelections = initialInvariantSelections
    lowered.algorithmPhase = .lowered
    lowered.orderedIntProofActionNames = orderedIntProofActionNames
    lowered.scalarCopyRoutes = scalarCopyRoutes
    lowered.sequentialAssignmentTargets = sequentialAssignmentTargets
    lowered.sourceSpecDefaultDeadlockWitness = sourceSpecDefaultDeadlockWitness
    lowered.orderedIntSourceComponents = orderedIntSourceComponents
    return lowered
  }

  private func validateAlgorithmPlacements() throws {
    for algorithm in sourceAlgorithms {
      try AlgorithmPlacementValidator.validate(algorithm.model)
    }
  }

  func validateAuthoredProperties(algorithm: CompiledAuthoredPlusCalAlgorithmPlan?, layout: CompiledLayout) throws {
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
    declarationOrder: AuthoredPlusCalDeclarationOrder,
    layout: CompiledLayout,
    declarations: RenderedModule,
    parameterNames: [String] = []
  ) throws -> AuthoredPlusCalModule {
    let declarationSections = authoredPlusCalDeclarationSections(order: declarationOrder, declarations: declarations)
    return try authoredPlusCalModule(algorithm: plusCalAlgorithm, layout: layout, declarations: declarations,
      prelude: declarationSections.prelude, define: declarationSections.define,
      postTranslation: declarationSections.postTranslation, parameterNames: parameterNames)
  }

  func authoredPlusCalModule(
    algorithm plusCalAlgorithm: CompiledAuthoredPlusCalAlgorithmPlan,
    layout: CompiledLayout, declarations: RenderedModule,
    prelude: [String], define: [String], postTranslation: [String],
    parameterNames: [String] = [], requiredModules: Set<StandardModule> = []
  ) throws -> AuthoredPlusCalModule {
    let sourcePropertyIDs = plusCalAlgorithm.properties.map(\.id)
    let sourceProperties = Set(sourcePropertyIDs)
    let propertyIDs = sourcePropertyIDs + (layout.stateProperties + layout.temporalProperties)
      .filter { !sourceProperties.contains($0.id)
        && !plusCalAlgorithm.translatorOwnedPropertyNames.contains($0.declaration.name) }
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
    let module = AuthoredPlusCalModule(
      name: metadata.name,
      extendsModules: metadata.authoredPlusCalExtends + requiredModules.map(\.rawValue).sorted().filter { !metadata.authoredPlusCalExtends.contains($0) },
      constants: constantDeclaration(including: parameterNames).map { [$0] } ?? [],
      preludeDeclarations: declarations.localDefinitions + prelude,
      algorithm: plusCalAlgorithm,
      defineDeclarations: define,
      postTranslationDeclarations: postTranslationDeclarations,
      refinements: declarations.refinements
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

  private func authoredPlusCalDeclarationSections(
    order: AuthoredPlusCalDeclarationOrder,
    declarations: RenderedModule
  ) -> AuthoredPlusCalDeclarationSections {
    func text(_ declaration: AuthoredPlusCalDeclarationOrder.Reference) -> String {
      switch declaration {
      case .definition(let index): return declarations.definitions[index]
      case .instance(let index): return declarations.instances[index]
      }
    }
    return .init(prelude: order.prelude.map(text), define: order.define.map(text),
                 postTranslation: order.postTranslation.map(text))
  }

  private func authoredPlusCalSymmetry(layout: CompiledLayout, parameterNames: [String]) throws -> [String] {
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

private struct AuthoredPlusCalDeclarationSections {
  let prelude: [String]
  let define: [String]
  let postTranslation: [String]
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
  case .unchanged, .guard_, .authoredGuard: return []
  case .and(let a, let b): return assignedVars(a).union(assignedVars(b))
  case .or(let a, let b): return assignedVars(a).union(assignedVars(b))
  case .ifElse(_, let t, let e): return assignedVars(t).union(assignedVars(e))
  case .define(_, _, let b): return assignedVars(b)
  case .existsAction(_, _, let b): return assignedVars(b)
  }
}
