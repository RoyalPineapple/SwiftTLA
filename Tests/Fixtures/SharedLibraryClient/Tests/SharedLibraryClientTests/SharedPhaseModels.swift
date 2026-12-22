import SharedPhaseLibrary
import SwiftTLA
import SwiftTLAMacros

@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel, names: named(init))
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
