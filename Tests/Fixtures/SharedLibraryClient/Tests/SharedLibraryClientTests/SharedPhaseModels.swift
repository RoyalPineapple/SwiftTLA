import SharedPhaseLibrary
import SwiftTLA
import SwiftTLAMacros

@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel)
macro SharedModel() = #externalMacro(module: "SharedPhasePlugin", type: "SharedPhasePlugin.ModelMacro")

@SharedModel
struct AdmissionGate {
    var phase: SharedPhase = SharedPhase.available

    @Action("admit") mutating func admit() throws {
        try require(phase == SharedPhase.available)
        phase = SharedPhase.occupied
    }
}

@SharedModel
struct ReleaseGate {
    var phase: SharedPhase = SharedPhase.occupied

    @Action("release") mutating func release() throws {
        try require(phase == SharedPhase.occupied)
        phase = SharedPhase.available
    }
}
