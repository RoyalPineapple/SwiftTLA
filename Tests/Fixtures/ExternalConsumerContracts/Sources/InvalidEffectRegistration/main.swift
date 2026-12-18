import SwiftTLA
import SwiftTLAMacros

// Invalid: @Effects goes on an enum.
@Effects protocol Signals: Sendable { func stop() }
@Effects enum Commands: Sendable { case stop }
@Effects enum Message: Sendable { case stop }

@TLAModel(effects: Commands.self, effects: Message.self)
struct Mixed {
    private(set) var count: Int = 0

    @Action mutating func stop() {
        count = 1
        effects.stop()
    }
}

@TLAModel
struct Plain {
    private(set) var count: Int = 0

    @Action mutating func stop() {
        count = 1
    }
}

let _ = try Plain.Machine.makeMachine().connect { _ in }
