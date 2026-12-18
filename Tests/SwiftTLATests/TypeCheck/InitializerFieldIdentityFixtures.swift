import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct InitializerFieldIdentityModel {
    private(set) var origin: Int = #anyOf(3...4)
    private(set) var decoy: Int = 4
    private(set) var copied: Int

    init() {
        copied = origin
    }

    @TLAName("Clear") @Action mutating func clear() {
        copied = 0
    }
}
