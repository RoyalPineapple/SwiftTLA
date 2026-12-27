import SwiftTLA

/// The model macro of the ports whose models name declarations from another module: the German protocol's shared
/// types. `UpstreamModelPlugin` links them. Its roles and conformances are `@TLAModel`'s: the member role writes the
/// members of each conformance the extension role may give, so a conformance left out here leaves them unsatisfied.
@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel, SystemMemberModel, _SaysOutputs,
          _LinkedModel, _LinkedComposable, SwiftTLA.Model, _HeldFields, names: named(init))
macro PortModel() = #externalMacro(module: "UpstreamModelPlugin", type: "UpstreamModelPlugin.ModelMacro")
