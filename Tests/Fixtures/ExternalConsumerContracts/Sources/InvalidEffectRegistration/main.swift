import SwiftTLA
import SwiftTLAMacros

// Invalid: @Outputs goes on an enum inside its model, and a model has one.
@Outputs enum Stray: Sendable { case stop }

@TLAModel
struct Mixed {
    @Outputs protocol Signals: Sendable { func stop() }
    @Outputs enum Commands: Sendable { case stop }
    @Outputs enum Message: Sendable { case stop }

    private(set) var count: Int = 0

    @Action mutating func stop() {
        count = 1
        outputs.stop()
    }
}
