import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct EnabledStateViewFixture {
    private(set) var ready = true

    @Action mutating func consume() throws {
        try #when(ready)
        ready = false
    }

    @Action mutating func replenish() throws {
        try #when(!ready)
        ready = true
    }

    private var canConsume: Bool { isEnabled(.action(.consume)) }
    private func canProceed() -> Bool { canConsume }

    @TLAName("DirectEnabled") @StateView var directReady: Bool { isEnabled(.action(.consume)) }
    @TLAName("IndirectEnabled") @StateView var indirectReady: Bool { canProceed() }
}
