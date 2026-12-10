import SwiftTLA
import SwiftTLAMacros

@TLAEffects
enum LampCommand: Hashable, Sendable {
    case light(level: Int)
}

@TLAModel
enum Lamp {
    struct State { var level = 0 }
    enum Action: String, CaseIterable, Sendable { case brighten }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, effects: LampCommand.self) { state, effects in
            Do(Action.brighten) {
                state.level.set(state.level + 1)
                effects.light(level: state.level)
            }
        }
    }
}

typealias LampSession = TransitionEffectSession<Lamp.Machine, Lamp.Action, LampCommandRequests>

actor LampOwner {
    var session: LampSession?

    // Valid: the session is made on this actor and stays here.
    func connect() throws {
        session = try Lamp.Machine.makeMachine().connect { _ in { _ in } }
    }
}

// Invalid: a session cannot leave the actor that made it.
func takeSession(from owner: LampOwner) async -> LampSession? {
    await owner.session
}

// Invalid: code with no actor cannot connect a session.
func connectWithNoActor() throws -> LampSession {
    try Lamp.Machine.makeMachine().connect { _ in { _ in } }
}

// Invalid: a session is not Sendable.
func requireSendable<Value: Sendable>(_: Value.Type) {}
requireSendable(LampSession.self)
