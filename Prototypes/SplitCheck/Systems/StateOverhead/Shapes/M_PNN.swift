import SwiftTLA
import SwiftTLAMacros

// process=yes inner=none heldLink=none
@Fair @TLAModel
struct M_PNN {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    @Action mutating func ring() {
        rung = true
    }
    @Process private static func run() async throws {
        try await finish()
    }
    @Step private mutating func finish() throws {
        try #when(rung)
        outputs.done()
    }
}
