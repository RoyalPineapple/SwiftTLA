@_exported import SwiftTLADeclarations
@_exported import SwiftTLAStandardLibraries
import SwiftTLA

/// Generates a typed Swift state machine from a struct's source model.
///
/// The generated surface includes `State`, `Action`, direct
/// execution, and a typed actor that owns the generated machine.
/// Supply `named:` to use a different formal module name while keeping the Swift type name.
@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel)
public macro TLAModel(refinementTarget: Bool = false, named: StaticString? = nil) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "ModelMacro")

/// Declares a source model for `@TLAModel`.
///
/// `#spec` is the compile-time boundary for the PlusCal-shaped authoring DSL.
/// The enclosing model's Swift name is used unless a different TLA+ module
/// name is supplied. The macro validates the name and body shape, then produces the
/// `TLASpec` source model consumed by `@TLAModel`.
@freestanding(expression)
public macro spec(@SpecBuilder _ body: () -> [SpecComponent]) -> TLASpec = #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec(@SpecBuilder scoped body: (SpecificationScope) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec(_ name: StaticString, @SpecBuilder _ body: () -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec(_ name: StaticString, @SpecBuilder scoped body: (SpecificationScope) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro")

/// Sets the published TLA identifier of a state field, action case or struct model helper.
@attached(peer)
public macro TLAName(_ name: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Keeps a stored variable of a struct model in its execution snapshot and formal model only.
/// A refinement target may accept checked formal string labels for an enum-valued dictionary.
@attached(peer)
public macro Control(refinementLabels: Bool = false) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Names the record field that holds the case of an enum whose cases carry payloads: `@TLATag("type")` makes
/// its values `[type |-> "phase1a", ...]`. Without it the field is `tag`. `@TLAName` on a case sets its tag.
@attached(peer)
public macro TLATag(_ field: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Marks a mutating method of a `@TLAModel` struct as the action with this TLA+ name. Each parameter ranges over a
/// domain: a Bool over both values, a finite enum over its cases, and any other over the values written on it:
/// `@Action("Phase2a") mutating func propose(@In(1...1) ballot: Int, manager: Manager)`.
@attached(peer)
public macro Action(_ name: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")
/// An action the behaviours must be fair to: `@Action("Receive", fairness: .weak)`.
@attached(peer)
public macro Action(_ name: StaticString, fairness: ActionFairness) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")
/// Fair only to steps that change `value`: `@Action("Get", fairness: .weak, on: \Self.op)`, TLA+ `WF_op(Get)`.
@attached(peer)
public macro Action(_ name: StaticString, fairness: ActionFairness, on value: AnyKeyPath) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// A fairness obligation on a struct model, optionally quantified over one method parameter.
/// `@Fairness var progress: FairnessRule<Action> { .weak(.next) }`
@attached(peer)
public macro Fairness() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Marks a Boolean property of a `@TLAModel` struct as the invariant with this TLA+ name.
@attached(peer)
public macro Invariant(_ name: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Uses this computed @Invariant to select initial states. The invariant remains available for checking.
@attached(peer)
public macro Initial() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// A state predicate the checker should try to reach.
@attached(peer)
public macro Reachable(_ name: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// A requirement on configuration inputs and constants. A model with only assumptions
/// evaluates them without generating a state machine.
@attached(peer)
public macro Assumption() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Limits which states the checker explores. The action remains available to public dispatch.
@attached(peer)
public macro Constraint() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Filters checker transitions with a method that receives the projected value before and after the step.
/// Public action execution still uses the original transition.
@attached(peer)
public macro ActionConstraint(on value: AnyKeyPath) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Names a computed state projection that a check can use as its search identity.
@attached(peer)
public macro StateView(_ name: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Permutes a finite set or independently permutes the two configuration sets in a pair.
@attached(peer)
public macro Symmetry(_ name: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// A temporal property of a struct model, named by its TLA+ operator.
/// A method checks the whole formula separately for each argument in its domain.
/// `@Temporal("Served") func served(@In(\Self.seats) seat: Int) -> TemporalProperty { .alwaysEventually(eating[seat]!) }`
/// `@Temporal("Liveness") var liveness: TemporalProperty { .leadsTo(terminated, terminationDetected) }`.
@attached(peer)
public macro Temporal(_ name: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Gives an authored State or Configuration field a report label.
@attached(peer)
public macro TLAName(label: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Binds a model's computed property to a linked formal module or to one typed instance of it.
@attached(peer)
public macro TLAInstance() = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Restricts a Configuration field to an explicit formal set of allowed values.
@attached(peer)
public macro TLADomain<Domain: FormalSetValue, Expression: TypedExpression<Domain>>(_ domain: Expression) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "ConfigurationDomainMacro")

/// Computes a domain from the formal value of an earlier Configuration field.
@attached(peer)
public macro TLADomain<Root, Input: TLAValueType, Domain: FormalSetValue, Expression: TypedExpression<Domain>>(
    from input: KeyPath<Root, Input>, _ domain: (ModelParameter<Input>) -> Expression
) = #externalMacro(module: "SwiftTLAModelPlugin", type: "ConfigurationDomainMacro")

/// A total dictionary whose keys are exactly the members of an earlier Configuration field.
@attached(peer)
public macro TLADomain<Root, Keys: FormalSetValue, Values: FormalSetValue, Expression: TypedExpression<Values>>(
    keys: KeyPath<Root, Keys>, values: Expression
) = #externalMacro(module: "SwiftTLAModelPlugin", type: "ConfigurationDomainMacro")

@attached(memberAttribute)
@attached(member, names: arbitrary)
public macro _TLAActionPayloads(
    _ names: String..., formalIdentityPayloads: [String: [Int]] = [:], implicitTerminal: String? = nil,
    deliveryActions: [String] = []
) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "ModelMacro")

@attached(member, names: arbitrary)
@attached(extension, conformances: _AuthoredModelState)
public macro _TLAState(_ effects: Any.Type = Never.self, shadowedInt: Bool = false, formalIdentityFields: [String] = []) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "AuthoredStateMacro")

@freestanding(expression)
public macro spec<S: _AuthoredModelState>(_ state: S.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec<S: _AuthoredModelState>(_ state: S.Type, named name: StaticString? = nil, initially: S.InitialDomains, @SpecBuilder _ body: (S.Fields) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable>(_ state: S.Type, actions: A.Type, named name: StaticString? = nil, @SpecBuilder scoped body: (SpecificationScope) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable>(_ state: S.Type, actions: A.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable>(_ state: S.Type, actions: A.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields, SpecificationScope) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable>(_ state: S.Type, actions: A.Type, named name: StaticString? = nil, initially: S.InitialDomains, @SpecBuilder _ body: (S.Fields) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable>(_ state: S.Type, actions: A.Type, named name: StaticString? = nil, initially: S.InitialDomains, @SpecBuilder _ body: (S.Fields, SpecificationScope) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable, E>(_ state: S.Type, actions: A.Type, effects: E.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields, SpecificationScope, S.Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro") where S.Effects: TransitionEffects, S.Effects.Declaration == E

@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable, E>(_ state: S.Type, actions: A.Type, effects: E.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields, S.Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro") where S.Effects: TransitionEffects, S.Effects.Declaration == E

@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable, E>(_ state: S.Type, actions: A.Type, effects: E.Type, named name: StaticString? = nil, initially: S.InitialDomains, @SpecBuilder _ body: (S.Fields, S.Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro") where S.Effects: TransitionEffects, S.Effects.Declaration == E

@freestanding(expression)
public macro spec<S: _AuthoredModelState, E>(_ state: S.Type, effects: E.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields, S.Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro") where S.Effects: TransitionEffects, S.Effects.Declaration == E

@freestanding(expression)
public macro spec<S: _AuthoredModelState, E>(_ state: S.Type, effects: E.Type, named name: StaticString? = nil, initially: S.InitialDomains, @SpecBuilder _ body: (S.Fields, S.Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro") where S.Effects: TransitionEffects, S.Effects.Declaration == E

/// Checks two models together. The two models are nested in the declaration that holds this specification.
///
/// `Deliver` wires an effect of one model to an action of the other. A rule (`Always`, `Invariant`, `Reachable`,
/// `LeadsTo`) reads `first.state`, `second.state` and `link.isQuiet`. `capacity` is the number of messages
/// one queue holds; write it as an integer literal.
@freestanding(expression)
public macro spec<First: ModelDefinition, Second: ModelDefinition>(
    running first: First.Type, _ second: Second.Type, capacity: Int = 2,
    @PairBuilder _ body: (MachineInPair<First>, MachineInPair<Second>, PairLink) -> [any PairComponent]
) -> TLASpec = #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro")

@attached(member, names: arbitrary)
@attached(extension, conformances: _AuthoredConfiguration)
public macro _TLAConfiguration(_ owner: Any.Type, formalIdentityFields: [String] = []) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "AuthoredConfigurationMacro")

/// A configured assumption with no machine state or actions.
@freestanding(expression)
public macro spec<C: _AuthoredConfiguration>(configuration: C.Type, named name: StaticString? = nil, @SpecBuilder _ body: (C.Fields) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable, C: _AuthoredConfiguration>(_ state: S.Type, actions: A.Type, configuration: C.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields, C.Fields) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro")

/// Initializes state after the configuration's parameter domains are in scope.
@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable, C: _AuthoredConfiguration>(_ state: S.Type, actions: A.Type, configuration: C.Type, named name: StaticString? = nil, @SpecBuilder scoped body: (SpecificationScope, C.Fields) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable, C: _AuthoredConfiguration, E>(_ state: S.Type, actions: A.Type, configuration: C.Type, effects: E.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields, C.Fields, S.Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro") where S.Effects.Declaration == E, S.Effects: TransitionEffects


/// Declares one family of transition effects using protocol methods or enum cases.
@attached(peer, names: suffixed(Requests))
public macro TLAEffects() = #externalMacro(module: "SwiftTLAModelPlugin", type: "EffectsMacro")

@freestanding(expression)
public macro spec<Effects: TransitionEffects>(effects: Effects.Type,
    @SpecBuilder _ body: (SpecificationScope, Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "SpecExpressionMacro")

/// A computed projection into another model's State. Include its Configuration as
/// the first element of a (configuration: ..., state: ...) tuple for a configured model.
@attached(peer)
public macro Refinement(_ name: StaticString? = nil, behavior: ModelBehavior = .specification) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Each awaited method owns one atomic turn. Give a process family an `@In` parameter.
/// An explicit algorithm name preserves the spelling in an existing PlusCal specification.
@attached(peer)
public macro Process(_ name: StaticString? = nil) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")
