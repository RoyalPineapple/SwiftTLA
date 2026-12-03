import SwiftTLA
import SwiftTLAMacros

@TLAEffects protocol Commands: Sendable { func stop() }
@TLAEffects enum Message: Sendable { case stop }

typealias LeakedRequest = CommandsRequests.Request

@TLAModel struct Mixed {
    enum Step: String, CaseIterable { case stop }

    static var spec: TLASpec {
        #spec(effects: CommandsRequests.self, effects: MessageRequests.self) { scope, effects in
            let count = scope.sharedVar(initial: 0)
            Do(Step.stop) {
                count.set(1)
                effects.stop()
            }
        }
    }
}

@TLAModel struct Plain {
    enum Step: String, CaseIterable { case stop }

    static var spec: TLASpec {
        #spec { scope in
            let count = scope.sharedVar(initial: 0)
            Do(Step.stop) { count.set(1) }
        }
    }
}

let _ = try Plain.makeMachine().connect { _ in }
