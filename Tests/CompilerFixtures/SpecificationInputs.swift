import SwiftTLA

// The remaining compiler regression fixtures exercise the former builder inputs in-package.
@freestanding(expression)
package macro spec(@SpecBuilder _ body: () -> [SpecComponent]) -> TLASpec = #externalMacro(module: "CompilerFixturePlugin", type: "SpecExpressionMacro")

@freestanding(expression)
package macro spec(@SpecBuilder scoped body: (SpecificationScope) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "CompilerFixturePlugin", type: "SpecExpressionMacro")

@freestanding(expression)
package macro spec(_ name: StaticString, @SpecBuilder _ body: () -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "CompilerFixturePlugin", type: "SpecExpressionMacro")

@freestanding(expression)
package macro spec(_ name: StaticString, @SpecBuilder scoped body: (SpecificationScope) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "CompilerFixturePlugin", type: "SpecExpressionMacro")

@freestanding(expression)
package macro spec<S: _FixtureModelState>(_ state: S.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "CompilerFixturePlugin", type: "SpecExpressionMacro")

@freestanding(expression)
package macro spec<S: _FixtureModelState>(_ state: S.Type, named name: StaticString? = nil, initially: S.InitialDomains, @SpecBuilder _ body: (S.Fields) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "CompilerFixturePlugin", type: "SpecExpressionMacro")

@freestanding(expression)
package macro spec<S: _FixtureModelState, A: Hashable & Sendable>(_ state: S.Type, actions: A.Type, named name: StaticString? = nil, @SpecBuilder scoped body: (SpecificationScope) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "CompilerFixturePlugin", type: "SpecExpressionMacro")

@freestanding(expression)
package macro spec<S: _FixtureModelState, A: Hashable & Sendable>(_ state: S.Type, actions: A.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "CompilerFixturePlugin", type: "SpecExpressionMacro")

@freestanding(expression)
package macro spec<S: _FixtureModelState, A: Hashable & Sendable>(_ state: S.Type, actions: A.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields, SpecificationScope) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "CompilerFixturePlugin", type: "SpecExpressionMacro")

@freestanding(expression)
package macro spec<S: _FixtureModelState, A: Hashable & Sendable>(_ state: S.Type, actions: A.Type, named name: StaticString? = nil, initially: S.InitialDomains, @SpecBuilder _ body: (S.Fields) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "CompilerFixturePlugin", type: "SpecExpressionMacro")

@freestanding(expression)
package macro spec<S: _FixtureModelState, A: Hashable & Sendable>(_ state: S.Type, actions: A.Type, named name: StaticString? = nil, initially: S.InitialDomains, @SpecBuilder _ body: (S.Fields, SpecificationScope) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "CompilerFixturePlugin", type: "SpecExpressionMacro")

@freestanding(expression)
package macro spec<S: _FixtureModelState, A: Hashable & Sendable, E>(_ state: S.Type, actions: A.Type, effects: E.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields, SpecificationScope, S.Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "CompilerFixturePlugin", type: "SpecExpressionMacro") where S.Effects: TransitionEffects, S.Effects.Declaration == E

@freestanding(expression)
package macro spec<S: _FixtureModelState, A: Hashable & Sendable, E>(_ state: S.Type, actions: A.Type, effects: E.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields, S.Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "CompilerFixturePlugin", type: "SpecExpressionMacro") where S.Effects: TransitionEffects, S.Effects.Declaration == E

@freestanding(expression)
package macro spec<S: _FixtureModelState, A: Hashable & Sendable, E>(_ state: S.Type, actions: A.Type, effects: E.Type, named name: StaticString? = nil, initially: S.InitialDomains, @SpecBuilder _ body: (S.Fields, S.Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "CompilerFixturePlugin", type: "SpecExpressionMacro") where S.Effects: TransitionEffects, S.Effects.Declaration == E

@freestanding(expression)
package macro spec<S: _FixtureModelState, E>(_ state: S.Type, effects: E.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields, S.Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "CompilerFixturePlugin", type: "SpecExpressionMacro") where S.Effects: TransitionEffects, S.Effects.Declaration == E

@freestanding(expression)
package macro spec<S: _FixtureModelState, E>(_ state: S.Type, effects: E.Type, named name: StaticString? = nil, initially: S.InitialDomains, @SpecBuilder _ body: (S.Fields, S.Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "CompilerFixturePlugin", type: "SpecExpressionMacro") where S.Effects: TransitionEffects, S.Effects.Declaration == E

/// A configured assumption with no machine state or actions.
@freestanding(expression)
package macro spec<C: _FixtureConfigurationInputs>(configuration: C.Type, named name: StaticString? = nil, @SpecBuilder _ body: (C.Fields) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "CompilerFixturePlugin", type: "SpecExpressionMacro")

@freestanding(expression)
package macro spec<S: _FixtureModelState, A: Hashable & Sendable, C: _FixtureConfigurationInputs>(_ state: S.Type, actions: A.Type, configuration: C.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields, C.Fields) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "CompilerFixturePlugin", type: "SpecExpressionMacro")

/// Initializes state after the configuration's parameter domains are in scope.
@freestanding(expression)
package macro spec<S: _FixtureModelState, A: Hashable & Sendable, C: _FixtureConfigurationInputs>(_ state: S.Type, actions: A.Type, configuration: C.Type, named name: StaticString? = nil, @SpecBuilder scoped body: (SpecificationScope, C.Fields) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "CompilerFixturePlugin", type: "SpecExpressionMacro")

@freestanding(expression)
package macro spec<S: _FixtureModelState, A: Hashable & Sendable, C: _FixtureConfigurationInputs, E>(_ state: S.Type, actions: A.Type, configuration: C.Type, effects: E.Type, named name: StaticString? = nil, @SpecBuilder _ body: (S.Fields, C.Fields, S.Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "CompilerFixturePlugin", type: "SpecExpressionMacro") where S.Effects.Declaration == E, S.Effects: TransitionEffects

@freestanding(expression)
package macro spec<Effects: TransitionEffects>(effects: Effects.Type,
    @SpecBuilder _ body: (SpecificationScope, Effects) -> [SpecComponent]) -> TLASpec =
    #externalMacro(module: "CompilerFixturePlugin", type: "SpecExpressionMacro")

package enum CompilerInput {
    case fixture
}

@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel)
package macro TLAModel(_ input: CompilerInput, refinementTarget: Bool = false) =
    #externalMacro(module: "CompilerFixturePlugin", type: "FixtureModelMacro")
