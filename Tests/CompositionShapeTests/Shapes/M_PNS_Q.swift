import SwiftTLA
import SwiftTLAMacros

// process=yes inner=none heldLink=send to Svc
@Fair @TLAModel
struct M_PNS_Q {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    private(set) var asked = false
    @Linked var svc: Svc
    @Action mutating func ring() throws -> Bool {
        try $svc.send(.ping)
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
