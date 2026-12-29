import SwiftTLA

@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: CheckableModel, ModelDefinition, StateMachine, ConfiguredGeneratedModel, SystemMemberModel, AssumptionModel, _SaysOutputs,
          Hashable, Equatable, GeneratedModelFields, GeneratedModelMachine, PublicDispatchMachine,
          ParameterlessGeneratedModel, LiveMachine, ActorMachine, UnconfiguredActorMachine, ConfiguredActorMachine,
          _PublicActionChecking,
          ServiceMachine, UnconfiguredSystemMemberMachine, SystemMemberMachine, _HeldMachine,
          _LinkedModel, _LinkedComposable, SwiftTLA.Model, _HeldFields, _AuthoredStepAssertions, Swift.Sendable,
          names: named(init), named(_heldFields))
macro TLAModel(outputs: Any.Type? = nil) = #externalMacro(module: "MenuPlugin", type: "MenuPlugin.ModelMacro")
