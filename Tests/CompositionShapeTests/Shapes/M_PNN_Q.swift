import SwiftTLA
import SwiftTLAMacros

// process=yes inner=none heldLink=none
@Fair @TLAModel
struct M_PNN_Q {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    private(set) var asked = false
    @Action mutating func ring() -> Bool {
        rung = true
        return rung
    }
    @Action mutating func ask() -> Bool {
        asked = true
        return true
    }
    @Process private static func run() async throws {
        try await finish()
    }
    @Step private mutating func finish() throws {
        try #when(rung)
        outputs.done()
    }
}
