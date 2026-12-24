import SwiftTLA

@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel, SystemMemberModel, names: named(init))
macro TLAModel(outputs: Any.Type? = nil) = #externalMacro(module: "SplitPlugin", type: "SplitPlugin.ModelMacro")
