import SharedPhaseLibrary
import SwiftTLA
import SwiftTLAMacros

@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: CheckableModel, ModelDefinition, StateMachine, ConfiguredGeneratedModel, SystemMemberModel, AssumptionModel, _SaysOutputs,
          Hashable, Equatable, GeneratedModelFields, GeneratedModelMachine, PublicDispatchMachine,
          ParameterlessGeneratedModel, LiveMachine, ActorMachine, UnconfiguredActorMachine, ConfiguredActorMachine,
          _PublicActionChecking,
          ServiceMachine, UnconfiguredSystemMemberMachine, SystemMemberMachine, _HeldMachine,
          _LinkedModel, _LinkedComposable, SwiftTLA.Model, _HeldFields, _AuthoredStepAssertions, Swift.Sendable,
          names: named(init), named(_heldFields))
macro SharedModel() = #externalMacro(module: "SharedPhasePlugin", type: "SharedPhasePlugin.ModelMacro")

@SharedModel
struct AdmissionGate {
    private(set) var phase: SharedPhase = SharedPhase.available

    @Action mutating func admit() throws {
        try #when(phase == SharedPhase.available)
        phase = SharedPhase.occupied
    }
}

@SharedModel
struct ReleaseGate {
    private(set) var phase: SharedPhase = SharedPhase.occupied

    @Action mutating func release() throws {
        try #when(phase == SharedPhase.occupied)
        phase = SharedPhase.available
    }
}
