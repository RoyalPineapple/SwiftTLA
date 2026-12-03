import SwiftTLA

/// Generates a typed Swift state machine from a struct's source model.
///
/// The generated surface includes `State`, `Action`, direct
/// execution, and a typed actor that owns the generated machine.
@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: StateMachine, ConfiguredGeneratedModel)
public macro TLAModel() = #externalMacro(module: "SwiftTLAPlugin", type: "ModelMacro")

@attached(member, names: named(defaultValue), named(finiteValues))
@attached(extension, conformances: FiniteTLAValueDomain)
public macro _TLAFiniteEnum() = #externalMacro(module: "SwiftTLAPlugin", type: "FiniteEnumMacro")

@attached(member, names: named(defaultValue))
public macro _TLAValueEnum() = #externalMacro(module: "SwiftTLAPlugin", type: "ValueEnumMacro")

@attached(member, names: named(expression))
@attached(extension, conformances: _GeneratedRecordValue, names: named(defaultValue), named(formalValueShape), named(tlaValue), named(init), named(_formalRecordFieldName))
public macro _TLARecordValue() = #externalMacro(module: "SwiftTLAPlugin", type: "RecordValueMacro")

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

/// Represents the stored properties of a Swift struct as a TLA+ tuple, in declaration order.
@attached(member, names: named(expression))
@attached(extension, conformances: _GeneratedTupleValue, names: named(defaultValue), named(formalValueShape), named(tlaValue), named(init), named(_formalTupleIndex), named(sourceIssue))
public macro TLATuple() = #externalMacro(module: "SwiftTLAPlugin", type: "TupleValueMacro")

/// Declares one family of transition effects using protocol methods or enum cases.
@attached(peer, names: suffixed(Requests))
public macro TLAEffects() = #externalMacro(module: "SwiftTLAPlugin", type: "EffectsMacro")

@freestanding(expression)
public macro spec<Effects: TransitionEffects>(effects: Effects.Type,
    @SpecBuilder _ body: (SpecificationScope, Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "SwiftTLAPlugin", type: "SpecExpressionMacro")
