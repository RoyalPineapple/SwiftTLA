import SwiftTLA

extension TLASpec {
  package var enclosingIntRoots: Set<String> {
    Set(variables.lazy.filter {
      $0.origin == .source && ($0.resolvedValueType == .int || ($0.resolvedValueType == nil && $0.generatedSwiftType == "Int"))
    }.map(\.name))
  }

  func loweredSourceModel() throws -> TLASpec {
    if let diagnostic = diagnostics.first { throw diagnostic }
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

    // An action clears the requests and appends to them below. A process turn runs the author's method, which records its own.
    if let cases = outputCases {
      guard actions.allSatisfy({ action in
        if case .authoredTurn(let turn) = action.body { return turn.position == .input }
        return false
      }) else {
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
      var allFinished: StateExpr?
      for algorithm in sourceAlgorithms {
        try algorithm.requireValid()
        let enclosingStateNames = Set(variables.map(\.name))
        let resolved = algorithm.model.resolvingAtomicSteps(
          enclosingStateNames: enclosingStateNames, enclosingIntRoots: enclosingIntRoots)
        var lowered = AlgorithmLowerer.lower(
          resolved,
          processNames: resolved.exportedProcessNames(enclosingVariables: variables),
          enclosingStateNames: enclosingStateNames,
          formalOperatorDefinitions: formalOperatorDefinitions
        )
        if !variables.isEmpty, algorithm.model.processes.isEmpty, algorithm.model.procedures.isEmpty {
          let completeVariables = variables + lowered.variables
          lowered.actions = lowered.actions.map { $0.completingFrame(variables: completeVariables) }
        }
        if sourceAlgorithms.count > 1 {
          // Each process keeps its own counter. The model stops only once every process has finished.
          // Claims read it by the name of the process's position field.
          let name = AlgorithmLowerer.counterName(ofProcess: resolved.name)
          guard let index = lowered.variables.firstIndex(where: { $0.origin == .programCounter }),
                !(variables + lowered.variables).contains(where: { $0.name == name }) else {
            throw CompilationDiagnostic(code: .invalidAlgorithm, stage: .validation, path: "algorithms.\(resolved.name)",
              expected: "a position for each of several processes", actual: "a process without a position of its own",
              nextSafeAction: "Report this compiler defect; no generated output is safe to use.")
          }
          lowered.variables[index] = NamedVar(name: name, initialization: lowered.variables[index].initialization,
            origin: .programCounter)
          lowered.actions.removeAll(where: \.isTermination)
          // The lowered steps read "the program counter"; here that is this process's own.
          lowered.actions = lowered.actions.map { action in
            NamedAction(name: action.name, body: action.body.namingProgramCounter(name), bindings: action.bindings,
              isTermination: action.isTermination)
          }
          let finished = AlgorithmLowerer.finished(resolved, counter: .variable(name))
          allFinished = allFinished.map { .and($0, finished) } ?? finished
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
      if let allFinished {
        actions.append(NamedAction(name: CompilerControlSymbol.terminatingAction.rawValue, body: .guard_(allFinished),
          isTermination: true))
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
      symmetrySets: symmetrySets,
      sourceAlgorithms: sourceAlgorithms
    )
    lowered.checkedActionInputs = checkedActionInputs
    lowered.actionConstraints = actionConstraints
    lowered.parameters = parameters
    lowered.stateViews = stateViews
    lowered.generatedRefinements = generatedRefinements
    lowered.fairnessProfiles = fairnessProfiles
    lowered.algorithmPhase = .lowered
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
