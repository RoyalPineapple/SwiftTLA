import SwiftTLA
import SwiftTLAMacros

/// `increment` is always enabled. `claim` is enabled once.
@TLAModel
struct ConcurrentSendCounter {
    private(set) var count: Int = 0
    private(set) var claims: Int = 0

    @Action("increment") mutating func increment() {
        count += 1
    }

    @Action("claim") mutating func claim() throws {
        try require(claims == 0)
        claims = 1
    }
}
