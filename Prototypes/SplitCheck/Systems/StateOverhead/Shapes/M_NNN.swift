import SwiftTLA
import SwiftTLAMacros

// process=no inner=none heldLink=none
@TLAModel
struct M_NNN {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    @Action mutating func ring() {
        rung = true
        outputs.done()
    }
}
