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

    // An action clears the requests and appends to them below. A process step assigns its whole list once: the parser
    // wrote it so (`ProcessStepRequests`).
    if let cases = outputCases {
      guard actions.isEmpty else {
        throw CompilationDiagnostic(code: .invalidAlgorithm, stage: .validation, path: "effects",
          expected: "@Action methods and process steps", actual: "other action owners",
          nextSafeAction: "Request effects in @Action methods or in the steps of a @Process.")
      }
      let item: CompiledValueType = cases.count > 1 ? .union(cases) : cases.first ?? .tuple([])
      variables.append(.init(name: TransitionEffectCall.root, initialization: .expression(TransitionEffectCall.empty),
        tlaName: "requestedEffects", resolvedValueType: .array(item), origin: .compiler))
    }
    for sourceStep in sourceAtomicSteps {
      let step: AtomicStep
      if outputCases != nil {
        let reset = AlgorithmStatementModel.set(target: .root(TransitionEffectCall.root), value: TransitionEffectCall.empty)
        step = AtomicStep(model: .init(label: sourceStep.model.label,
          statements: [reset] + sourceStep.model.statements), bindings: sourceStep.bindings)
      } else {
        step = sourceStep
      }
      let lowered = try AlgorithmLowerer.lowerAtomicStep(step, avoiding: Set(variables.map(\.name)))
      actions.append(.init(name: step.model.label.name, body: lowered.action, bindings: step.bindings))
      invariants += lowered.assertions.enumerated().map {
        NamedStatePredicate(name: CompilerAssertionName.step(label: step.model.label.name, ordinal: $0.offset),
          body: step.bindings.reversed().reduce($0.element) { body, binding in
            .forAll(binding.domain, binding.name, body)
          })
      }
    }

    if algorithmPhase == .source {
      for algorithm in sourceAlgorithms {
        try algorithm.requireValid()
        let enclosingStateNames = Set(variables.map(\.name))
        let resolved = algorithm.model.resolvingAtomicSteps(
          enclosingStateNames: enclosingStateNames, enclosingIntRoots: enclosingIntRoots)
        var lowered = AlgorithmLowerer.lower(
          resolved,
          processNames: resolved.exportedProcessNames(enclosingVariables: variables),
          enclosingStateNames: enclosingStateNames,
          formalOperatorDefinitions: formalOperatorDefinitions,
          enumerateInitialControl: !initialInvariantSelections.isEmpty
        )
        if !variables.isEmpty, algorithm.model.processes.isEmpty, algorithm.model.procedures.isEmpty {
          let completeVariables = variables + lowered.variables
          lowered.actions = lowered.actions.map { $0.completingFrame(variables: completeVariables) }
        }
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

    actions = actions.map { $0.completingFrame(variables: variables) }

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
    lowered.checkedActionInputs = checkedActionInputs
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
    lowered.preferredStart = preferredStart
    return lowered
  }

  private func validateAlgorithmPlacements() throws {
    for algorithm in sourceAlgorithms {
      try AlgorithmPlacementValidator.validate(algorithm.model)
    }
  }
}

package func assignedVars(_ e: ActionExpr) -> Set<ActionTarget> {
  switch e {
  case .assign(let target, _): return [target]
  case .authoredTurn, .unchanged, .guard_, .authoredGuard, .queueCapacityGuard: return []
  case .and(let a, let b): return assignedVars(a).union(assignedVars(b))
  case .or(let a, let b): return assignedVars(a).union(assignedVars(b))
  case .ifElse(_, let t, let e): return assignedVars(t).union(assignedVars(e))
  case .define(_, _, let b): return assignedVars(b)
  case .existsAction(_, _, let b): return assignedVars(b)
  }
}
