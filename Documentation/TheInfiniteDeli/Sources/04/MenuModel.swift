import SwiftTLA

@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel, SystemMemberModel, _SaysOutputs,
          _LinkedModel, _LinkedComposable, SwiftTLA.Model, _HeldFields, names: named(init))
macro TLAModel(outputs: Any.Type? = nil) = #externalMacro(module: "MenuPlugin", type: "MenuPlugin.ModelMacro")
