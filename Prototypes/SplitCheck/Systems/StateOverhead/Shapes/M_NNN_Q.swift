import SwiftTLA
import SwiftTLAMacros

// process=no inner=none heldLink=none
@TLAModel
struct M_NNN_Q {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    private(set) var asked = false
    @Action mutating func ring() {
        rung = true
        outputs.done()
    }
    @Action mutating func ask() -> Bool {
        asked = true
        return true
    }
}
