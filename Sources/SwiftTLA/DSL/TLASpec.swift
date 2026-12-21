import SwiftTLAFormalStrings

package enum VariableOrigin: Sendable, Equatable {
  case source
  case compiler
  case programCounter
  case procedureStack
}

package enum VariableInitialization: Sendable, Equatable {
  case value(TLAValue)
  case expression(StateExpr)
  case memberOf(StateExpr)
  /// The value of a closed expression. The lowerer folds it to a literal with its own operators, so the variable
  /// compiles, renders and identifies exactly as `.value` of that literal.
  case closed(StateExpr)

  package var normalized: Self {
    switch self {
    case .expression(.value(let value)), .closed(.value(let value)): return .value(value)
    default: return self
    }
  }
}

package struct NamedVar: Sendable, CustomStringConvertible, Equatable {
  package let name: String
  package let tlaName: String?
  package let displayLabel: String?
  package let initialization: VariableInitialization
  package let generatedSwiftType: String?
  package let resolvedValueType: CompiledValueType?
  package let authoredSwiftType: AuthoredSwiftType?
  package let origin: VariableOrigin

  package init(
    name: String, initial: TLAValue
  ) {
    self.init(
      name: name,
      initialization: .value(initial),
      generatedSwiftType: nil,
      origin: .source
    )
  }

  package init(
    name: String, initialization: VariableInitialization,
    tlaName: String? = nil, displayLabel: String? = nil,
    generatedSwiftType: String? = nil,
    resolvedValueType: CompiledValueType? = nil,
    authoredSwiftType: AuthoredSwiftType? = nil,
    origin: VariableOrigin
  ) {
    self.name = name
    self.tlaName = tlaName
    self.displayLabel = displayLabel
    self.initialization = initialization.normalized
    self.generatedSwiftType = generatedSwiftType
    self.resolvedValueType = resolvedValueType
    self.authoredSwiftType = authoredSwiftType
    self.origin = origin
  }
  package var description: String {
    switch initialization {
    case .value(let value): return "\(name) = \(value)"
    case .expression(let expression): return "\(name) = \(expression)"
    case .memberOf(let set): return "\(name) \\in \(set)"
    case .closed(let expression): return "\(name) = \(expression)"
    }
  }
}
package struct ActionBinding: Sendable, Hashable {
  package let name: String
  package let domain: StateExpr
  package let generatedSwiftType: String?

  package init(name: String, values: [TLAValue]) {
    self.init(name: name, values: values, generatedSwiftType: nil)
  }

  package init(name: String, values: [TLAValue], generatedSwiftType: String?) {
    self.init(name: name, domain: .setLiteral(values.map(StateExpr.value)), generatedSwiftType: generatedSwiftType)
  }

  package init(name: String, domain: StateExpr, generatedSwiftType: String?) {
    self.name = name
    self.domain = domain
    self.generatedSwiftType = generatedSwiftType
  }

  package var literalMembers: [TLAValue]? {
    domain.literalSetMembers
  }
}

extension StateExpr {
  package var literalSetMembers: [TLAValue]? {
    if case .typedEmptySet = self { return [] }
    guard case .setLiteral(let expressions) = self else { return nil }
    let members = expressions.compactMap { expression -> TLAValue? in
      guard case .value(let value) = expression else { return nil }
      return value
    }
    return members.count == expressions.count ? members : nil
  }
}
package protocol ActionParameterDescriptor: Sendable {
  var actionBinding: ActionBinding { get }
  var generatedSwiftType: String { get }
}
package struct ActionParameter<Domain: TLAValueType>: Sendable {
  public let name: String
  public let values: [Domain]
  public init(_ name: String, values: [Domain]) {
    self.name = name
    self.values = values
  }
  package var actionBinding: ActionBinding {
    ActionBinding(
      name: name,
      values: values.map(\.tlaValue),
      generatedSwiftType: generatedSwiftType
    )
  }
  public var generatedSwiftType: String { swiftSurfaceTypeName(for: Domain.self) }
}
extension ActionParameter: ActionParameterDescriptor, TypedExpression {
  public var expr: Expr<Domain> { Expr(.variable(name)) }
  public var stateExpr: StateExpr { expr.stateExpr }
}
package func formalActionCall(named name: String, arguments: [TLAValue]) -> String {
  arguments.isEmpty ? name : "\(name)(\(arguments.map(\.description).joined(separator: ", ")))"
}

/// One formal action with concrete argument values at a source or tool boundary.
public struct FormalActionCall: Codable, Sendable, Hashable, CustomStringConvertible {
  public let name: String
  public let arguments: [TLAValue]
  public init(name: String, arguments: [TLAValue] = []) {
    self.name = name
    self.arguments = arguments
  }
  public var description: String {
    formalActionCall(named: name, arguments: arguments)
  }
}
package struct NamedAction: Sendable, CustomStringConvertible, Equatable {
  package let name: String
  package let body: ActionExpr
  package let bindings: [ActionBinding]
  package let sourceIssue: SourceModelIssue?
  package let isTermination: Bool

  package init(name: String, body: ActionExpr, bindings: [ActionBinding] = []) {
    self.init(name: name, body: body, bindings: bindings, isTermination: false)
  }

  package init(
    name: String,
    body: ActionExpr,
    bindings: [ActionBinding] = [],
    isTermination: Bool
  ) {
    self.name = name
    self.body = body
    self.bindings = bindings
    self.sourceIssue = Self.bindingIssue(action: name, bindings: bindings)
    self.isTermination = isTermination
  }

  private static func bindingIssue(action: String, bindings: [ActionBinding]) -> SourceModelIssue? {
    var names = Set<String>()
    for binding in bindings {
      guard !binding.name.isEmpty else {
        return .actionBinding(action: action, parameter: nil, problem: "a parameter has no name")
      }
      if let members = binding.literalMembers {
        guard Set(members).count == members.count else {
          return .actionBinding(action: action, parameter: binding.name, problem: "the domain contains duplicate values")
        }
      }
      guard names.insert(binding.name).inserted else {
        return .actionBinding(action: action, parameter: binding.name, problem: "the name is declared more than once")
      }
    }
    return nil
  }
  package var description: String {
    let parameters = bindings.map(\.name).joined(separator: ", ")
    return "\(name)\(parameters.isEmpty ? "" : "(\(parameters))"): \(body)"
  }
}
package struct NamedTemporal: Sendable, CustomStringConvertible, Equatable {
  package let name: String
  package let expr: TemporalCondition<StateExpr>
  package let bindings: [ActionBinding]
  package let reference: PropertyReference?
  package init(name: String, expr: TemporalCondition<StateExpr>) {
    self.init(name: name, expr: expr, bindings: [])
  }
  package init(name: String, expr: TemporalCondition<StateExpr>, bindings: [ActionBinding], reference: PropertyReference? = nil) {
    self.name = name
    self.expr = expr
    self.bindings = bindings
    self.reference = reference
  }
  package var description: String { "\(name): \(expr)" }

  package func substitutingVariables(_ replacements: [String: StateExpr]) -> NamedTemporal {
    let scoped = bindings.reversed().reduce(StateExpr.tupleLiteral(expr.predicates)) { body, binding in
      .forAll(binding.domain, binding.name, body)
    }
    var substituted = StateExpr.substituteVariables(replacements, in: scoped)
    let bindings = bindings.map { binding -> ActionBinding in
      guard case .forAll(let domain, let name, let body) = substituted else {
        preconditionFailure("Substitution must preserve temporal binding scopes")
      }
      substituted = body
      return ActionBinding(name: name, domain: domain, generatedSwiftType: binding.generatedSwiftType)
    }
    guard case .tupleLiteral(let predicates) = substituted else {
      preconditionFailure("Substitution must preserve the temporal predicate list")
    }
    var index = 0
    let expression = expr.map { _ in
      defer { index += 1 }
      return predicates[index]
    }
    return NamedTemporal(name: name, expr: expression, bindings: bindings, reference: reference)
  }
}
/// Gate-checked getters have an identity for specialization, but no second executable body.
package enum PredicateBody<Expression: Sendable>: Sendable {
  case expression(Expression)
  case getter(swift: String, formal: String, identity: String)

  package func mapExpression<Value: Sendable>(_ transform: (Expression) throws -> Value) rethrows -> PredicateBody<Value> {
    switch self {
    case .expression(let expression): .expression(try transform(expression))
    case .getter(let swift, let formal, let identity): .getter(swift: swift, formal: formal, identity: identity)
    }
  }
}

extension PredicateBody: Equatable where Expression: Equatable {}

package struct NamedStatePredicate: Sendable, CustomStringConvertible, Equatable {
  package let name: String
  package let body: PredicateBody<StateExpr>
  package let reference: PropertyReference?
  package init(name: String, body: StateExpr, reference: PropertyReference? = nil) {
    self.init(name: name, body: .expression(body), reference: reference)
  }
  package init(name: String, body: PredicateBody<StateExpr>, reference: PropertyReference? = nil) {
    self.name = name
    self.body = body
    self.reference = reference
  }
  package func mapExpression(_ transform: (StateExpr) -> StateExpr) -> Self {
    .init(name: name, body: body.mapExpression(transform), reference: reference)
  }
  package var description: String {
    switch body {
    case .expression(let expression): "\(name): \(expression)"
    case .getter: name
    }
  }
}

extension Array where Element == ConstantDecl {
  package func value(named name: String) -> TLAValue? {
    first { $0.name == name }?.value
  }

  package func replacing(with replacements: [ConstantDecl]) -> [ConstantDecl] {
    filter { current in !replacements.contains { $0.name == current.name } } + replacements
  }
}
public enum StandardModule: String, Sendable, Hashable, CaseIterable {
  case integers = "Integers"
  case naturals = "Naturals"
  case finiteSets = "FiniteSets"
  case sequences = "Sequences"
  case tlc = "TLC"
  case randomization = "Randomization"

  package var exportedDeclarationNames: Set<String> {
    switch self {
    case .integers: DeclarationNames.integers
    case .naturals: ["Nat"]
    case .finiteSets: DeclarationNames.finiteSets
    case .sequences: DeclarationNames.sequences
    case .tlc: DeclarationNames.tlc
    case .randomization: ["RandomSubset", "RandomSetOfSubsets", "TestRandomSetOfSubsets"]
    }
  }
}

package func canonicalStandardModules(_ modules: [StandardModule]) -> [StandardModule] {
  modules.reduce(into: []) { orderedModules, module in
    if orderedModules.contains(module) == false { orderedModules.append(module) }
  }
}

public struct TLASpec: Sendable {
  package enum AlgorithmPhase: Sendable, Equatable {
    case source
    case lowered
  }
  package var name: String
  package var variables: [NamedVar]
  package var constants: [ConstantDecl]
  package var parameters: [ModelParameterDeclaration] = []
  package var checkingRegisters: [CheckingRegisterDeclaration] = []
  package var publicActionDeclarations: [(reference: PropertyReference, declaration: any PublicActionDeclaration)] = []
  package var stateViews: [StateView] = []
  package var validationScenarios: [ValidationDeclaration] = []
  package var fairnessProfiles: [FairnessProfileDecl] = []
  /// Parameters supplied by a named TLA+ `INSTANCE … WITH` declaration.
  package var formalParameters: [FormalModuleParameter]
  /// A linked authored library requires its consumers to supply every declared parameter.
  package var requiresCompleteInstanceBindings = false
  package var actions: [NamedAction]
  package var invariants: [NamedStatePredicate]
  package var initialInvariantSelections: [PropertyReference] = []
  package var reachabilityProperties: [NamedStatePredicate]
  package var temporalProperties: [NamedTemporal]
  package var fairness: [FairnessCondition]
  package var assumptions: [ModelPredicateClause]
  package var checkDeadlock: Bool
  package var extendsModules: [StandardModule]
  package var constraints: [ModelPredicateClause]
  package var actionConstraints: [ModelPredicateClause] = []
  package var recursiveFuncs: [RecursiveFunc]
  /// Executable, higher-order operator definitions retained as formal AST data.
  package var formalOperatorDefinitions: [FormalOperatorDefinition]
  /// Imported modules remain separate source files; compilation links their operators.
  package var imports: [TLASpec]
  /// Model-scoped replacement bindings for imported module operators.
  package var importConfigurations: [FormalModuleConfiguration]
  /// Named source-level TLA+ `INSTANCE` declarations.
  package var moduleInstances: [FormalModuleInstance]
  package var refinements: [RefinementDecl]
  package var generatedModelInstances: [any GeneratedModelInstanceSource] = []
  package var generatedRefinements: [any GeneratedModelRefinementSource] = []
  package var symmetrySets: [SymmetrySet]
  /// The authored Algorithm declaration that the compiler lowers to actions over the program counter.
  package var sourceAlgorithms: [Algorithm]
  package var outputCases: [CompiledValueType]?
  /// Resolved input references for each authored method. Absence means its
  /// declaration still requires sibling information. An empty set is complete.
  package var checkedActionInputs: [String: Set<String>] = [:]
  package var sourceAtomicSteps: [AtomicStep] = []
  package var algorithmPhase: AlgorithmPhase
  /// Actions of a straight-line Int algorithm. Their additions report an overflow at the failing assignment.
  package var diagnostics: [SourceParseDiagnostic] = []
  /// The authored State's default start, one closed expression per field. The lowerer folds each to a value for
  /// the generated `makeMachine()`; it is not part of the formal specification or its identity.
  package var preferredStart: [(field: String, value: StateExpr)]?

  package init(
    name: String, variables: [NamedVar], constants: [ConstantDecl] = [],
    formalParameters: [FormalModuleParameter] = [],
    actions: [NamedAction], invariants: [NamedStatePredicate], reachabilityProperties: [NamedStatePredicate] = [], temporalProperties: [NamedTemporal] = [],
    fairness: [FairnessCondition] = [], assumptions: [ModelPredicateClause] = [], checkDeadlock: Bool = true,
    extendsModules: [StandardModule] = [.integers],
    constraints: [ModelPredicateClause] = [],
    recursiveFuncs: [RecursiveFunc] = [],
    formalOperatorDefinitions: [FormalOperatorDefinition] = [], imports: [TLASpec] = [],
    importConfigurations: [FormalModuleConfiguration] = [],
    moduleInstances: [FormalModuleInstance] = [], refinements: [RefinementDecl] = [], symmetrySets: [SymmetrySet] = [],
    sourceAlgorithms: [Algorithm] = []
  ) {
    self.name = name
    self.variables = variables
    self.constants = constants
    self.formalParameters = formalParameters
    self.actions = actions
    self.invariants = invariants
    self.reachabilityProperties = reachabilityProperties
    self.temporalProperties = temporalProperties
    self.fairness = fairness
    self.assumptions = assumptions
    self.checkDeadlock = checkDeadlock
    self.extendsModules = canonicalStandardModules(extendsModules)
    self.constraints = constraints
    self.recursiveFuncs = recursiveFuncs
    self.formalOperatorDefinitions = formalOperatorDefinitions
    self.imports = imports
    self.importConfigurations = importConfigurations
    self.moduleInstances = moduleInstances
    self.refinements = refinements
    self.symmetrySets = symmetrySets
    self.sourceAlgorithms = sourceAlgorithms
    self.algorithmPhase = sourceAlgorithms.isEmpty ? .lowered : .source
  }

  package var description: String {
    var lines = ["Spec \"\(name)\""]
    lines.append("  Variables:")
    for v in variables { lines.append("    \(v)") }
    lines.append("  Actions:")
    for a in actions { lines.append("    \(a)") }
    lines.append("  Invariants:")
    for i in invariants { lines.append("    \(i)") }
    if !temporalProperties.isEmpty {
      lines.append("  Temporal:")
      for t in temporalProperties { lines.append("    \(t.name): \(t.expr)") }
    }
    if !fairness.isEmpty {
      lines.append("  Fairness:")
      for f in fairness { lines.append("    \(f)") }
    }
    return lines.joined(separator: "\n")
  }
}
package protocol SpecComponent: Sendable {}

/// A named state projection that a validation can use as its visited-state identity.
package struct StateView: SpecComponent {
    package let name: String
    package let expression: StateExpr

    package init<Value>(_ name: String, _ expression: some TypedExpression<Value>) {
        self.init(name: name, expression: expression.stateExpr)
    }

    package init(name: String, expression: StateExpr) {
        self.name = name
        self.expression = expression
    }
}
package struct VarDecl: SpecComponent, Sendable {
  package let name: String
  package let tlaName: String?
  package let displayLabel: String?
  package let initialization: VariableInitialization
  package let generatedSwiftType: String?
  package init(
    _ name: String,
    initialization: VariableInitialization,
    tlaName: String? = nil, displayLabel: String? = nil,
    generatedSwiftType: String? = nil
  ) {
    self.name = name
    self.tlaName = tlaName
    self.displayLabel = displayLabel
    self.initialization = initialization.normalized
    self.generatedSwiftType = generatedSwiftType
  }
}
package struct ActionDecl: SpecComponent, Sendable {
  package let name: String
  package let body: ActionExpr
  package let bindings: [ActionBinding]
  package init(
    _ name: String,
    _ body: ActionExpr,
    bindings: [ActionBinding] = []
  ) {
    self.name = name
    self.body = body
    self.bindings = bindings
  }
}
public struct InvDecl: ModelProperty, SpecComponent {
  public let reference: PropertyReference
  public let name: String
  public let body: StateExpr
  package init(_ name: String, _ body: StateExpr) {
    self.init(reference: .init(name: name), body: body)
  }
  package init(reference: PropertyReference, body: StateExpr) {
    self.reference = reference
    self.name = reference.name
    self.body = body
  }
}

package struct InitialStatesDecl: SpecComponent {
  package let invariant: PropertyReference
  package init(invariant: PropertyReference) { self.invariant = invariant }
}

public struct ReachableDecl: ModelProperty, SpecComponent {
  public let reference: PropertyReference
  public let name: String
  public let body: StateExpr
  package init(_ name: String, _ body: StateExpr) {
    self.init(reference: .init(name: name), body: body)
  }
  package init(reference: PropertyReference, body: StateExpr) {
    self.reference = reference
    self.name = reference.name
    self.body = body
  }
}
public struct TemporalDecl: ModelProperty, SpecComponent {
  public let reference: PropertyReference
  public let name: String
  public let expr: TemporalCondition<StateExpr>
  package let bindings: [ActionBinding]
  package init(_ name: String, _ expr: TemporalCondition<StateExpr>) {
    self.init(reference: .init(name: name), expr: expr)
  }
  package init(reference: PropertyReference, expr: TemporalCondition<StateExpr>, bindings: [ActionBinding] = []) {
    self.bindings = bindings
    self.reference = reference
    self.name = reference.name
    self.expr = expr
  }
}
package struct FairnessDecl: SpecComponent {
  package let condition: FairnessCondition
  package init(_ condition: FairnessCondition) { self.condition = condition }
}
package struct ConstantDecl: SpecComponent, Sendable, Equatable {
  package let name: String
  package let value: TLAValue
  package let sourceIssue: SourceModelIssue?

  package init(_ name: String, _ value: TLAValue) {
    self.init(name, source: value)
  }

  package init(_ name: String, source: some TLAValueConvertible) {
    self.name = name
    self.value = source.tlaValue
    self.sourceIssue = source.sourceIssue
  }
}
package enum FormalModuleParameterKind: String, Sendable, Equatable {
  /// Emits a TLA+ `CONSTANTS` declaration.
  case constant
  /// Emits a TLA+ `VARIABLES` declaration. This is used when an instance
  /// substitutes a state-level module symbol, as `ClientCentric` does for
  /// `Keys` and `Values`.
  case variable
}

package struct FormalModuleParameter: SpecComponent, StateExprConvertible, Sendable, Equatable {
  package let name: String
  package let kind: FormalModuleParameterKind

  package init(_ name: String, kind: FormalModuleParameterKind = .constant) {
    self.name = name
    self.kind = kind
  }

  package var stateExpr: StateExpr { .variable(name) }
}
/// A named formal operator that stays executable in the SwiftTLA AST.
public struct FormalOperatorDecl: SpecComponent, Equatable {
  public let definition: FormalOperatorDefinition

  public init(_ definition: FormalOperatorDefinition) {
    self.definition = definition
  }
}

public func FormalDefinition(
  _ name: String,
  parameters: [FormalParameter],
  body: StateExpr,
  dependsOn: [String] = []
) -> FormalOperatorDecl {
  FormalOperatorDecl(FormalOperatorDefinition(name: name, parameters: parameters, body: body, dependencies: dependsOn))
}

public func FormalDefinition<Body: StateExprConvertible>(
  _ name: String,
  parameters: [FormalParameter],
  body: Body,
  dependsOn: [String] = []
) -> FormalOperatorDecl {
  FormalOperatorDecl(FormalOperatorDefinition(name: name, parameters: parameters, body: body.stateExpr, dependencies: dependsOn))
}

/// Declares a unary executable formal operator and keeps raw AST values internal.
public func FormalDefinition<Input: TLAValueType>(
  _ name: String,
  taking: Input.Type,
  dependsOn: [String] = [],
  body: (Expr<Input>) -> some StateExprConvertible
) -> FormalOperatorDecl {
  let parameter = "value0"
  return FormalOperatorDecl(FormalOperatorDefinition(
    name: name,
    parameters: [.value(parameter, typeName: swiftSurfaceTypeName(for: Input.self))],
    body: body(Expr<Input>(.variable(parameter))).stateExpr,
    dependencies: dependsOn
  ))
}

/// Declares a binary executable formal operator and keeps raw AST values internal.
public func FormalDefinition<First: TLAValueType, Second: TLAValueType>(
  _ name: String,
  taking: First.Type,
  _ second: Second.Type,
  dependsOn: [String] = [],
  body: (Expr<First>, Expr<Second>) -> some StateExprConvertible
) -> FormalOperatorDecl {
  let first = "value0"
  let second = "value1"
  return FormalOperatorDecl(FormalOperatorDefinition(
    name: name,
    parameters: [.value(first, typeName: swiftSurfaceTypeName(for: First.self)),
                 .value(second, typeName: swiftSurfaceTypeName(for: Second.self))],
    body: body(Expr<First>(.variable(first)), Expr<Second>(.variable(second))).stateExpr,
    dependencies: dependsOn
  ))
}
/// A named refinement of this specification by a module-instance specification.
package struct RefinementDecl: SpecComponent, ModelProperty, Equatable {
  package enum Operator: Sendable, Equatable {
    case spec
    case liveSpec
    case liveSpecEquals

    package init?(sourceName: String) {
      switch sourceName {
      case "spec": self = .spec
      case "liveSpec": self = .liveSpec
      case "liveSpecEquals": self = .liveSpecEquals
      default: return nil
      }
    }
  }

  package let name: String
  package let instance: FormalModuleInstanceReference
  package let reference: PropertyReference
  package let `operator`: Operator
  package let mappings: [RefinementMapping]

  package init(
    name: String,
    instance: FormalModuleInstanceReference,
    operator: Operator,
    mappings: [RefinementMapping],
    reference: PropertyReference? = nil
  ) {
    self.name = name
    self.instance = instance
    self.reference = reference ?? .init(name: name)
    self.operator = `operator`
    self.mappings = mappings
  }

  package static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.name == rhs.name && lhs.instance == rhs.instance
      && lhs.operator == rhs.operator && lhs.mappings == rhs.mappings
  }
}

/// One explicit source expression for an abstract module variable or parameter.
package struct RefinementMapping: Sendable, Equatable {
  package let target: String
  package let source: StateExpr

  package init<Value>(_ target: Var<Value>, from source: some StateExprConvertible) {
    self.target = target.name
    self.source = source.stateExpr
  }

  package init(_ target: FormalModuleParameter, from source: some StateExprConvertible) {
    self.target = target.name
    self.source = source.stateExpr
  }

  package init(target: String, source: StateExpr) {
    self.target = target
    self.source = source
  }
}

extension TLASpec {
  package func instanceArguments(for instance: FormalModuleInstance) -> [ModuleArgument] {
    guard let refinement = refinements.first(where: { $0.instance.resolves(instance) }) else {
      return instance.arguments
    }
    return refinement.mappings.map { .init($0.target, expression: $0.source) }
  }
}
package struct ModelPredicateClause: Sendable, Equatable {
  package let body: PredicateBody<StateExpr>
  package let sourceOffset: Int?

  package init(_ expression: StateExpr, sourceOffset: Int? = nil) {
    self.init(body: .expression(expression), sourceOffset: sourceOffset)
  }

  package init(body: PredicateBody<StateExpr>, sourceOffset: Int? = nil) {
    self.body = body
    self.sourceOffset = sourceOffset
  }

  package func mapExpression(_ transform: (StateExpr) -> StateExpr) -> Self {
    .init(body: body.mapExpression(transform), sourceOffset: sourceOffset)
  }
}

package struct AssumeDecl: SpecComponent, Equatable {
  package let expr: StateExpr
  package init(_ expr: StateExpr) { self.expr = expr }
}
package struct ExtendsDecl: SpecComponent, Equatable {
  package let modules: [StandardModule]
  package init(_ modules: [StandardModule]) { self.modules = modules }
}
package struct ConstraintDecl: SpecComponent, Equatable {
  package let body: StateExpr
  package init(_ body: StateExpr) { self.body = body }
}
package struct ActionConstraintDecl: SpecComponent, Equatable {
  package let body: StateExpr
  package init(_ body: StateExpr) { self.body = body }
}
package struct RecursiveFunc: Sendable, Equatable {
  package let name: String
  package let params: [String]
  package let body: StateExpr
  package init(name: String, params: [String], body: StateExpr) {
    self.name = name
    self.params = params
    self.body = body
  }
}
package struct RecursiveFuncDecl: SpecComponent, Equatable {
  package let funcDef: RecursiveFunc
  package init(_ funcDef: RecursiveFunc) { self.funcDef = funcDef }
}
@resultBuilder
package enum SpecBuilder {
  package static func buildBlock(_ components: [SpecComponent]...) -> [SpecComponent] {
    buildArray(components)
  }
  package static func buildPartialBlock(first component: [SpecComponent]) -> [SpecComponent] {
    component
  }
  package static func buildPartialBlock(
    accumulated: [SpecComponent], next component: [SpecComponent]
  ) -> [SpecComponent] {
    accumulated + component
  }
  package static func buildExpression(_ expr: VarDecl) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: ActionDecl) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: InvDecl) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: InitialStatesDecl) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: ReachableDecl) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: some PublicActionDeclaration & SpecComponent) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: StateView) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: ValidationDeclaration) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: FairnessProfileDecl) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: TemporalDecl) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: FairnessDecl) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: ConstantDecl) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: FormalModuleParameter) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: FormalOperatorDecl) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: AssumeDecl) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: ExtendsDecl) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: ImportDecl) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: FormalModuleInstance) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: RefinementDecl) -> [SpecComponent] { [expr] }
  package static func buildExpression<Model: ConfiguredGeneratedModel>(_ expr: GeneratedModelInstance<Model>) -> [SpecComponent] { [expr] }
  package static func buildExpression<Model: ConfiguredGeneratedModel>(_ expr: GeneratedModelRefinement<Model>) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: ConstraintDecl) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: ActionConstraintDecl) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: RecursiveFuncDecl) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: SymmetrySetDecl) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: Algorithm) -> [SpecComponent] { [expr] }
  package static func buildExpression(_ expr: AtomicStep) -> [SpecComponent] { [expr] }
  package static func buildExpression<T: TLAValueType>(_ expr: Var<T>) -> [SpecComponent] {
    buildExpression(Variable(expr))
  }
  package static func buildOptional(_ component: [SpecComponent]?) -> [SpecComponent] {
    component ?? []
  }
  package static func buildEither(first: [SpecComponent]) -> [SpecComponent] { first }
  package static func buildEither(second: [SpecComponent]) -> [SpecComponent] { second }
  package static func buildArray(_ components: [[SpecComponent]]) -> [SpecComponent] {
    components.flatMap { $0 }
  }
}
/// Generate DSL elements for each value in a sequence.
/// `ForEach([pPhase1, pPhase2, pPhase3]) { p in Action(...) }`
package func ForEach<C: Sequence>(_ values: C, @SpecBuilder _ body: (C.Element) -> [SpecComponent])
  -> [SpecComponent] {
  values.flatMap(body)
}
@resultBuilder
public enum InvariantBuilder {
  public static func buildBlock(_ components: StateExpr...) -> StateExpr {
    buildArray(components)
  }
  package static func buildExpression(_ expr: StateExpr) -> StateExpr { expr }
  public static func buildExpression(_ expr: some TypedExpression<Bool>) -> StateExpr { expr.stateExpr }
  public static func buildExpression(_ expr: Bool) -> StateExpr { .value(.bool(expr)) }
  public static func buildOptional(_ component: StateExpr?) -> StateExpr {
    component ?? .value(.bool(true))
  }
  public static func buildEither(first: StateExpr) -> StateExpr { first }
  public static func buildEither(second: StateExpr) -> StateExpr { second }
  public static func buildArray(_ components: [StateExpr]) -> StateExpr {
    if components.isEmpty { return .value(.bool(true)) }
    return components.dropFirst().reduce(components[0]) { .and($0, $1) }
  }
}
@resultBuilder
package enum ActionBuilder {
  package static func buildBlock(_ components: ActionExpr...) -> ActionExpr {
    if components.isEmpty { return .guard_(.value(.bool(true))) }
    return components.dropFirst().reduce(components[0]) { .and($0, $1) }
  }
  package static func buildExpression(_ expr: ActionExpr) -> ActionExpr { expr }
  package static func buildExpression(_ expr: StateExpr) -> ActionExpr { .guard_(expr) }
  package static func buildExpression(_ expr: some TypedExpression<Bool>) -> ActionExpr { .guard_(expr.stateExpr) }
  package static func buildExpression(_ expr: Bool) -> ActionExpr { .guard_(.value(.bool(expr))) }
  package static func buildOptional(_ component: ActionExpr?) -> ActionExpr {
    component ?? .guard_(.value(.bool(true)))
  }
  package static func buildEither(first: ActionExpr) -> ActionExpr { first }
  package static func buildEither(second: ActionExpr) -> ActionExpr { second }
}
@discardableResult
package func Variable(_ name: String, _ initial: some TLAValueConvertible) -> VarDecl {
  literalVariable(name, initial: initial, generatedSwiftType: nil)
}

private func literalVariable(
  _ name: String, initial: some TLAValueConvertible, generatedSwiftType: String?
) -> VarDecl {
  if let issue = initial.sourceIssue {
    return VarDecl(name, initialization: .expression(.sourceIssue(issue)))
  }
  return VarDecl(name, initialization: .value(initial.tlaValue), generatedSwiftType: generatedSwiftType)
}
@discardableResult
package func Variable(_ name: String, in values: some Sequence<some TLAValueConvertible>) -> VarDecl {
  let set = Set(values.map(\.tlaValue))
  let stateSet: StateExpr = .setLiteral(set.map { .value($0) })
  return VarDecl(name, initialization: .memberOf(stateSet))
}
package func swiftSurfaceTypeName<T>(for type: T.Type) -> String {
  ObjectIdentifier(type) == ObjectIdentifier(TLAValue.self)
    ? "TLAValue"
    : String(describing: type)
}
private func typedVariable<T>(_ ref: Var<T>, initialization: VariableInitialization) -> VarDecl {
  VarDecl(ref.name, initialization: initialization, generatedSwiftType: swiftSurfaceTypeName(for: T.self))
}

@discardableResult
package func Variable<T>(_ ref: Var<T>) -> VarDecl {
  if let issue = ref.sourceIssue {
    return VarDecl(ref.name, initialization: .expression(.sourceIssue(issue)))
  }
  guard let initial = ref.initial else {
    let issue = SourceModelIssue.missingVariableInitializer(name: ref.name, type: swiftSurfaceTypeName(for: T.self))
    return typedVariable(ref, initialization: .expression(.sourceIssue(issue)))
  }
  return typedVariable(ref, initialization: .value(initial))
}
@discardableResult
package func Variable<T>(_ ref: Var<T>, _ initial: T) -> VarDecl {
  literalVariable(ref.name, initial: initial, generatedSwiftType: swiftSurfaceTypeName(for: T.self))
}
@discardableResult
package func Variable<T>(_ ref: Var<T>, _ initial: some TypedExpression<T>) -> VarDecl {
  typedVariable(ref, initialization: .expression(initial.stateExpr))
}
@discardableResult
package func Variable<T, Domain: FormalSetValue>(
  _ ref: Var<T>, in values: some TypedExpression<Domain>
) -> VarDecl where Domain.Element == T {
  typedVariable(ref, initialization: .memberOf(values.stateExpr))
}
/// Expression-backed nondeterministic init evaluated during initial-state
/// computation.
@discardableResult
package func Variable(from name: String, _ range: StateExpr) -> VarDecl {
  VarDecl(name, initialization: .memberOf(range))
}
@discardableResult
package func Action(_ name: String, @ActionBuilder _ body: () -> ActionExpr) -> ActionDecl {
  ActionDecl(name, body())
}
@discardableResult
package func Action(
  _ name: String,
  parameters: [any ActionParameterDescriptor],
  @ActionBuilder _ body: () -> ActionExpr
) -> ActionDecl {
  ActionDecl(
    name,
    body(),
    bindings: parameters.map(\.actionBinding)
  )
}
/// Declares a named safety rule. Supply the formal name as a string literal.
public func Invariant(_ name: String = "", label: String? = nil, @InvariantBuilder _ body: () -> StateExpr) -> InvDecl {
  .init(reference: .init(name: name, displayLabel: label), body: body())
}
public func Reachable(_ name: String = "", label: String? = nil, @InvariantBuilder _ body: () -> StateExpr) -> ReachableDecl {
  .init(reference: .init(name: name, displayLabel: label), body: body())
}
package func LeadsTo(label: String? = nil, _ from: some TypedExpression<Bool>, _ to: some TypedExpression<Bool>) -> TemporalDecl {
  LeadsTo("", label: label, from, to)
}
public func LeadsTo(_ name: String, label: String? = nil, _ from: some TypedExpression<Bool>, _ to: some TypedExpression<Bool>) -> TemporalDecl {
  TemporalDecl(reference: .init(name: name, displayLabel: label), expr: .leadsTo(from.stateExpr, to.stateExpr))
}
package func Eventually(label: String? = nil, _ expr: some TypedExpression<Bool>) -> TemporalDecl {
  Eventually("", label: label, expr)
}
package func Eventually(_ name: String, label: String? = nil, _ expr: some TypedExpression<Bool>) -> TemporalDecl {
  TemporalDecl(reference: .init(name: name, displayLabel: label), expr: .eventually(expr.stateExpr))
}
package func Always(label: String? = nil, _ expr: some TypedExpression<Bool>) -> TemporalDecl {
  Always("", label: label, expr)
}
package func Always(_ name: String, label: String? = nil, _ expr: some TypedExpression<Bool>) -> TemporalDecl {
  TemporalDecl(reference: .init(name: name, displayLabel: label), expr: .always(expr.stateExpr))
}
package func AlwaysEventually(label: String? = nil, _ expr: some TypedExpression<Bool>) -> TemporalDecl {
  AlwaysEventually("", label: label, expr)
}
package func AlwaysEventually(_ name: String, label: String? = nil, _ expr: some TypedExpression<Bool>) -> TemporalDecl {
  TemporalDecl(reference: .init(name: name, displayLabel: label), expr: .alwaysEventually(expr.stateExpr))
}
package func EventuallyAlways(label: String? = nil, _ expr: some TypedExpression<Bool>) -> TemporalDecl {
  EventuallyAlways("", label: label, expr)
}
package func EventuallyAlways(_ name: String, label: String? = nil, _ expr: some TypedExpression<Bool>) -> TemporalDecl {
  TemporalDecl(reference: .init(name: name, displayLabel: label), expr: .eventuallyAlways(expr.stateExpr))
}
package func WeakFairness(_ action: ActionDecl) -> FairnessDecl {
  FairnessDecl(.weakFairness(action.name))
}
package func StrongFairness(_ action: ActionDecl) -> FairnessDecl {
  FairnessDecl(.strongFairness(action.name))
}
package func WeakFairness(_ step: AtomicStep) -> FairnessDecl {
  FairnessDecl(.weakFairness(step.model.label.name))
}
package func WeakFairness(anyOf steps: [AtomicStep]) -> FairnessDecl {
  FairnessDecl(.weakFairnessActionGroup(steps.map { $0.model.label.name }))
}
/// Groups enabled steps by their first argument (the actor), across all remaining argument choices.
package func WeakFairness(eachOf steps: [AtomicStep]) -> FairnessDecl {
  FairnessDecl(.weakFairnessEachActionGroup(steps.map { $0.model.label.name }))
}
package func StrongFairness(_ step: AtomicStep) -> FairnessDecl {
  FairnessDecl(.strongFairness(step.model.label.name))
}
package func StrongFairness(anyOf steps: [AtomicStep]) -> FairnessDecl {
  FairnessDecl(.strongFairnessActionGroup(steps.map { $0.model.label.name }))
}
/// Groups enabled steps by their first argument (the actor), across all remaining argument choices.
package func StrongFairness(eachOf steps: [AtomicStep]) -> FairnessDecl {
  FairnessDecl(.strongFairnessEachActionGroup(steps.map { $0.model.label.name }))
}
package func WeakFairness(each step: AtomicStep) -> FairnessDecl {
  FairnessDecl(.weakFairnessEachAction(step.model.label.name))
}
package func StrongFairness(each step: AtomicStep) -> FairnessDecl {
  FairnessDecl(.strongFairnessEachAction(step.model.label.name))
}
package func WeakFairness(_ step: AtomicStep, on projection: some TypedExpression) -> FairnessDecl {
  FairnessDecl(.projected(.weakFairness(step.model.label.name), projection.stateExpr))
}
package func StrongFairness(_ step: AtomicStep, on projection: some TypedExpression) -> FairnessDecl {
  FairnessDecl(.projected(.strongFairness(step.model.label.name), projection.stateExpr))
}
package struct SymmetrySet: Hashable, Sendable, CustomStringConvertible {
  package let variableName: String
  package let domain: SymmetryDomain
  package let reference: SymmetryReference?
  package let sourceIssue: SourceModelIssue?
  package init(variableName: String, values: Set<TLAValue>) {
    self.variableName = variableName
    domain = .finite(values)
    reference = nil
    sourceIssue = nil
  }
  package init(variableName: String, domain: SymmetryDomain, reference: SymmetryReference,
    sourceIssue: SourceModelIssue? = nil) {
    self.variableName = variableName
    self.domain = domain
    self.reference = reference
    self.sourceIssue = sourceIssue
  }
  package static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.variableName == rhs.variableName && lhs.domain == rhs.domain
  }
  package func hash(into hasher: inout Hasher) {
    hasher.combine(variableName)
    hasher.combine(domain)
  }
  package var description: String { "SYMMETRY \(variableName)" }
}
package func Constant(_ name: String, _ value: some TLAValueConvertible) -> ConstantDecl {
  ConstantDecl(name, source: value)
}
package func Assume(_ expr: some StateExprConvertible) -> AssumeDecl {
  AssumeDecl(expr.stateExpr)
}
package func Extends(_ modules: StandardModule...) -> ExtendsDecl {
  ExtendsDecl(modules)
}
package func Constraint(_ expr: some StateExprConvertible) -> ConstraintDecl {
  ConstraintDecl(expr.stateExpr)
}
package func DefineRecursive(
  _ name: String, params: [String], @InvariantBuilder body: () -> StateExpr
) -> RecursiveFuncDecl {
  RecursiveFuncDecl(RecursiveFunc(name: name, params: params, body: body()))
}
