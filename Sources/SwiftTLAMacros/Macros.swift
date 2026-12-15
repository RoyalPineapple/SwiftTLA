@_exported import SwiftTLADeclarations
@_exported import SwiftTLAStandardLibraries
import SwiftTLA

/// Generates a typed Swift state machine from a struct's source model.
///
/// The generated surface includes `State`, `Action`, direct
/// execution, and a typed actor that owns the generated machine.
@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel)
public macro TLAModel(refinementTarget: Bool = false) = #externalMacro(module: "SwiftTLAModelPlugin", type: "ModelMacro")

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

/// Sets the published TLA identifier of an authored state field or action case.
@attached(peer)
public macro TLAName(_ name: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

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

/// Fairness of a struct model as a whole, written on the struct: `@Fairness(.weak)` is TLA+ `WF_vars(Next)`;
/// `@Fairness(.weak, of: "Send", "Receive")` is fair to the group `Send \/ Receive`; `.weakForEach` is fair to
/// the group for each choice of the actions' parameters, as PlusCal's `fair process` is for each process.
@attached(peer)
public macro Fairness(_ kind: ActionFairness) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")
@attached(peer)
public macro Fairness(_ kind: ActionFairness, of actions: StaticString...) =
    #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Marks a Boolean property of a `@TLAModel` struct as the invariant with this TLA+ name.
@attached(peer)
public macro Invariant(_ name: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// A temporal property of a struct model, named by its TLA+ operator:
/// `@Temporal("Liveness") var liveness: TemporalProperty { .leadsTo(terminated, terminationDetected) }`.
@attached(peer)
public macro Temporal(_ name: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

/// Gives an authored State or Configuration field a report label.
@attached(peer)
public macro TLAName(label: StaticString) = #externalMacro(module: "SwiftTLAModelPlugin", type: "FormalNameMacro")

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
