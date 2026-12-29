import SwiftTLA
import SwiftTLAMacros

// process=yes inner=none heldLink=await Svc from process
@Fair @TLAModel
struct M_PNA_Q {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    private(set) var asked = false
    private(set) var reply = false
    @Linked var svc: Svc
    @Action mutating func ring() -> Bool {
        rung = true
        return rung
    }
    @Action mutating func ask() -> Bool {
        asked = true
        return true
    }
    @Process private static func run() async throws {
        let answer = try await svc.ask()
        try await finish(answer)
    }
    @Step private mutating func finish(_ answer: Bool) throws {
        try #when(rung)
        reply = answer
        outputs.done()
    }
}
