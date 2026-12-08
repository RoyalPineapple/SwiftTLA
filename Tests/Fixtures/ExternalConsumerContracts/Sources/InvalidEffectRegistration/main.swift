import SwiftTLA
import SwiftTLAMacros

@TLAEffects protocol Commands: Sendable { func stop() }
@TLAEffects enum Message: Sendable { case stop }

typealias LeakedRequest = CommandsRequests.Request

@TLAModel enum Mixed {
    struct State { var count = 0 }
    enum Action: String, CaseIterable, Sendable { case stop }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, effects: Commands.self, effects: Message.self) { state, effects in
            Do(Action.stop) {
                state.count.set(1)
                effects.stop()
            }
        }
    }
}

@TLAModel enum Plain {
    struct State { var count = 0 }
    enum Action: String, CaseIterable, Sendable { case stop }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.stop) { state.count.set(1) }
        }
    }
}

let _ = try Plain.Machine.makeMachine().connect { _ in }
