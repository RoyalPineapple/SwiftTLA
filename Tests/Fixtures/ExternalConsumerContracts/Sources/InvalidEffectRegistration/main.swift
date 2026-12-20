import SwiftTLA
import SwiftTLAMacros

// Invalid: @Outputs goes on an enum.
@Outputs protocol Signals: Sendable { func stop() }
@Outputs enum Commands: Sendable { case stop }
@Outputs enum Message: Sendable { case stop }

@TLAModel(outputs: Commands.self, outputs: Message.self)
struct Mixed {
    private(set) var count: Int = 0

    @Action mutating func stop() {
        count = 1
        outputs.stop()
    }
}
