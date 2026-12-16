import SwiftTLA
import SwiftTLAMacros

@TLAEffects protocol Commands: Sendable { func stop() }
@TLAEffects enum Message: Sendable { case stop }

typealias LeakedRequest = CommandsRequests.Request

@TLAModel(effects: Commands.self, effects: Message.self)
struct Mixed {
    var count: Int = 0

    @Action("stop") mutating func stop() {
        count = 1
        effects.stop()
    }
}

@TLAModel
struct Plain {
    var count: Int = 0

    @Action("stop") mutating func stop() {
        count = 1
    }
}

let _ = try Plain.Machine.makeMachine().connect { _ in }
