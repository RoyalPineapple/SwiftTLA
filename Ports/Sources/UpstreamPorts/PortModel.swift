import SwiftTLA

/// The model macro of the ports whose models name declarations from another module: the German protocol's shared
/// types. `UpstreamModelPlugin` links them.
@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel, names: named(init))
macro PortModel() = #externalMacro(module: "UpstreamModelPlugin", type: "UpstreamModelPlugin.ModelMacro")
