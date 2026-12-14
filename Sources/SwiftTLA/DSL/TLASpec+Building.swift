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
