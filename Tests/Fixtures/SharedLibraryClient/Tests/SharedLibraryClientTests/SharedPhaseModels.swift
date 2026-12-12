import SharedPhaseLibrary
import SwiftTLA
import SwiftTLAMacros

@attached(member, names: arbitrary)
@attached(memberAttribute)
@attached(extension, conformances: ModelDefinition, StateMachine, ConfiguredGeneratedModel)
macro SharedModel() = #externalMacro(module: "SharedPhasePlugin", type: "SharedPhasePlugin.ModelMacro")

@SharedModel
enum AdmissionGate {
    struct State { var phase: SharedPhase = SharedPhase.available }
    enum Action: String, CaseIterable, Sendable { case admit }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.admit, when: state.phase == SharedPhase.available) {
                state.phase.set(SharedPhase.occupied)
            }
        }
    }
}

@SharedModel
enum ReleaseGate {
    struct State { var phase: SharedPhase = SharedPhase.occupied }
    enum Action: String, CaseIterable, Sendable { case release }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.release, when: state.phase == SharedPhase.occupied) {
                state.phase.set(SharedPhase.available)
            }
        }
    }
}
