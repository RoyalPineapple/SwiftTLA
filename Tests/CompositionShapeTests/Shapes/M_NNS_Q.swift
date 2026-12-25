import SwiftTLA
import SwiftTLAMacros

// process=no inner=none heldLink=send to Svc
@TLAModel
struct M_NNS_Q {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    private(set) var asked = false
    @Linked var svc: Svc
    @Action mutating func ring() throws {
        try $svc.send(.ping)
        rung = true
        outputs.done()
    }
    @Action mutating func ask() -> Bool {
        asked = true
        return true
    }
}
