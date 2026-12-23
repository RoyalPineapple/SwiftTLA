import SwiftTLA
import SwiftTLAMacros

// process=yes inner=none heldLink=send to Svc
@Fair @TLAModel
struct M_PNS {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    @Linked var svc: Svc
    @Action mutating func ring() throws {
        try $svc.send(.ping)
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
