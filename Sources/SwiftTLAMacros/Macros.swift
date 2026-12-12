import SwiftTLA

/// Generates a typed Swift state machine from a struct's source model.
///
/// The generated surface includes `State`, `Action`, direct
/// execution, and a typed actor that owns the generated machine.
@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel)
public macro TLAModel(refinementTarget: Bool = false) = #externalMacro(module: "SwiftTLAPlugin", type: "ModelMacro")

@attached(member, names: named(defaultValue), named(finiteValues), named(_formalSetIndex), named(equal), named(hash),
          named(_formalHashInputs), named(_formalHash), named(_formalEqualityClasses), named(_formallyEqual), named(_formalKind))
@attached(extension, conformances: FiniteTLAValueDomain)
public macro _TLAFiniteEnum() = #externalMacro(module: "SwiftTLAPlugin", type: "FiniteEnumMacro")

@attached(member, names: named(defaultValue))
public macro _TLAValueEnum() = #externalMacro(module: "SwiftTLAPlugin", type: "ValueEnumMacro")

@attached(member, names: named(expression))
@attached(extension, conformances: _GeneratedRecordValue,
          names: named(defaultValue), named(formalValueShape), named(tlaValue), named(init), named(_formalRecordFieldName),
          named(_formallyEqual), named(_formalHash), named(equal), named(hash), named(_formalKind))
public macro _TLARecordValue() = #externalMacro(module: "SwiftTLAPlugin", type: "RecordValueMacro")

/// The formal value of an enum whose cases carry payloads: a record tagged with the case name.
@attached(extension, conformances: TLAValueType, names: named(defaultValue), named(tlaValue), named(init))
public macro _TLAVariantValue() = #externalMacro(module: "SwiftTLAPlugin", type: "VariantValueMacro")

/// A struct or enum that models in other modules use: declare it once, in a module the models' plugin links
/// (`@TLAModelPlugin(Node.self, ...)`). A model names it as it names its own nested types, and two models that share it
/// map it with `from:` instead of `projecting:`. Its formal value is the one the same declaration has nested in a model.
@attached(member, names: named(_tlaSource), named(expression), named(defaultValue), named(finiteValues),
          named(_formalSetIndex), named(equal), named(hash), named(_formalHashInputs), named(_formalHash),
          named(_formalEqualityClasses), named(_formallyEqual), named(_formalKind))
@attached(extension, conformances: TLALinked, FiniteTLAValueDomain, _GeneratedRecordValue,
          names: named(tlaSwiftName), named(tlaLinkage), named(defaultValue), named(formalValueShape), named(tlaValue),
          named(init), named(_formalRecordFieldName), named(_formallyEqual), named(_formalHash), named(equal), named(hash),
          named(_formalKind))
public macro TLAShared() = #externalMacro(module: "SwiftTLAPlugin", type: "SharedTypeMacro")

/// Links an authored namespace of Swift helper functions into a model plugin.
@attached(member, names: arbitrary)
@attached(extension, conformances: TLALinked, names: named(tlaSwiftName), named(tlaLinkage))
public macro TLALibrary() = #externalMacro(module: "SwiftTLAPlugin", type: "LibraryMacro")

/// Declares a source model for `@TLAModel`.
///
/// `#spec` is the compile-time boundary for the PlusCal-shaped authoring DSL.
/// The enclosing model's Swift name is used unless a different TLA+ module
/// name is supplied. The macro validates the name and body shape, then produces the
/// `TLASpec` source model consumed by `@TLAModel`.
@freestanding(expression)
public macro spec(@SpecBuilder _ body: () -> [SpecComponent]) -> TLASpec = #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec(@SpecBuilder scoped body: (SpecificationScope) -> [SpecComponent]) -> TLASpec = #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec(_ name: StaticString, @SpecBuilder _ body: () -> [SpecComponent]) -> TLASpec = #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec(_ name: StaticString, @SpecBuilder scoped body: (SpecificationScope) -> [SpecComponent]) -> TLASpec = #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro")

/// Sets the published TLA identifier of an authored state field or action case.
@attached(peer)
public macro TLAName(_ name: StaticString) = #externalMacro(module: "SwiftTLAPlugin", type: "FormalNameMacro")

/// Gives an authored State or Configuration field a report label.
@attached(peer)
public macro TLAName(label: StaticString) = #externalMacro(module: "SwiftTLAPlugin", type: "FormalNameMacro")

/// Restricts a Configuration field to an explicit formal set of allowed values.
@attached(peer)
public macro TLADomain<Domain: FormalSetValue, Expression: TypedExpression<Domain>>(_ domain: Expression) = #externalMacro(module: "SwiftTLAPlugin", type: "ConfigurationDomainMacro")

/// Computes a domain from the formal value of an earlier Configuration field.
@attached(peer)
public macro TLADomain<Root, Input: TLAValueType, Domain: FormalSetValue, Expression: TypedExpression<Domain>>(
    from input: KeyPath<Root, Input>, _ domain: (ModelParameter<Input>) -> Expression
) = #externalMacro(module: "SwiftTLAPlugin", type: "ConfigurationDomainMacro")

/// A total dictionary whose keys are exactly the members of an earlier Configuration field.
@attached(peer)
public macro TLADomain<Root, Keys: FormalSetValue, Values: FormalSetValue, Expression: TypedExpression<Values>>(
    keys: KeyPath<Root, Keys>, values: Expression
) = #externalMacro(module: "SwiftTLAPlugin", type: "ConfigurationDomainMacro")

@attached(memberAttribute)
@attached(member, names: named(Label), named(==), named(hash))
public macro _TLAActionPayloads(_ names: String..., formalIdentityPayloads: [String: [Int]] = [:]) = #externalMacro(module: "SwiftTLAPlugin", type: "ModelMacro")

@attached(member, names: arbitrary)
@attached(extension, conformances: _AuthoredModelState)
public macro _TLAState(_ effects: Any.Type = Never.self, shadowedInt: Bool = false, formalIdentityFields: [String] = []) = #externalMacro(module: "SwiftTLAPlugin", type: "AuthoredStateMacro")

@freestanding(expression)
public macro spec<S: _AuthoredModelState>(_ state: S.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec<S: _AuthoredModelState>(_ state: S.Type, named name: StaticString? = nil, initially: S.InitialDomains, @SpecBuilder _ body: (S.Fields) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable>(_ state: S.Type, actions: A.Type, named name: StaticString? = nil, @SpecBuilder scoped body: (SpecificationScope) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable>(_ state: S.Type, actions: A.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable>(_ state: S.Type, actions: A.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields, SpecificationScope) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable>(_ state: S.Type, actions: A.Type, named name: StaticString? = nil, initially: S.InitialDomains, @SpecBuilder _ body: (S.Fields) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable>(_ state: S.Type, actions: A.Type, named name: StaticString? = nil, initially: S.InitialDomains, @SpecBuilder _ body: (S.Fields, SpecificationScope) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable, E>(_ state: S.Type, actions: A.Type, effects: E.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields, SpecificationScope, S.Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro") where S.Effects: TransitionEffects, S.Effects.Declaration == E

@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable, E>(_ state: S.Type, actions: A.Type, effects: E.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields, S.Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro") where S.Effects: TransitionEffects, S.Effects.Declaration == E

@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable, E>(_ state: S.Type, actions: A.Type, effects: E.Type, named name: StaticString? = nil, initially: S.InitialDomains, @SpecBuilder _ body: (S.Fields, S.Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro") where S.Effects: TransitionEffects, S.Effects.Declaration == E

@freestanding(expression)
public macro spec<S: _AuthoredModelState, E>(_ state: S.Type, effects: E.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields, S.Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro") where S.Effects: TransitionEffects, S.Effects.Declaration == E

@freestanding(expression)
public macro spec<S: _AuthoredModelState, E>(_ state: S.Type, effects: E.Type, named name: StaticString? = nil, initially: S.InitialDomains, @SpecBuilder _ body: (S.Fields, S.Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro") where S.Effects: TransitionEffects, S.Effects.Declaration == E

/// Checks two models together. The two models are nested in the declaration that holds this specification.
///
/// `Deliver` wires an effect of one model to an action of the other. A rule (`Always`, `Invariant`, `Reachable`,
/// `LeadsTo`) reads `first.state`, `second.state` and `link.isQuiet`. `capacity` is the number of messages
/// one queue holds; write it as an integer literal.
@freestanding(expression)
public macro spec<First: ModelDefinition, Second: ModelDefinition>(
    running first: First.Type, _ second: Second.Type, capacity: Int = 2,
    @PairBuilder _ body: (MachineInPair<First>, MachineInPair<Second>, PairLink) -> [any PairComponent]
) -> TLASpec = #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro")

@attached(member, names: arbitrary)
@attached(extension, conformances: _AuthoredConfiguration)
public macro _TLAConfiguration(_ owner: Any.Type, formalIdentityFields: [String] = []) = #externalMacro(module: "SwiftTLAPlugin", type: "AuthoredConfigurationMacro")

/// A configured assumption with no machine state or actions.
@freestanding(expression)
public macro spec<C: _AuthoredConfiguration>(configuration: C.Type, named name: StaticString? = nil, @SpecBuilder _ body: (C.Fields) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable, C: _AuthoredConfiguration>(_ state: S.Type, actions: A.Type, configuration: C.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields, C.Fields) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro")

/// Initializes state after the configuration's parameter domains are in scope.
@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable, C: _AuthoredConfiguration>(_ state: S.Type, actions: A.Type, configuration: C.Type, named name: StaticString? = nil, @SpecBuilder scoped body: (SpecificationScope, C.Fields) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro")

@freestanding(expression)
public macro spec<S: _AuthoredModelState, A: Hashable & Sendable, C: _AuthoredConfiguration, E>(_ state: S.Type, actions: A.Type, configuration: C.Type, effects: E.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields, C.Fields, S.Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro") where S.Effects.Declaration == E, S.Effects: TransitionEffects


/// Declares one family of transition effects using protocol methods or enum cases.
@attached(peer, names: suffixed(Requests))
public macro TLAEffects() = #externalMacro(module: "SwiftTLAPlugin", type: "EffectsMacro")

@freestanding(expression)
public macro spec<Effects: TransitionEffects>(effects: Effects.Type,
    @SpecBuilder _ body: (SpecificationScope, Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro")
