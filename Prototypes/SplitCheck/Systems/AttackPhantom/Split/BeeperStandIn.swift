// PLANTED generator bug: the process step `hello` became a public action. P1 must fail; it does not.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct BeeperStandIn {
    @Outputs
    enum Output: Hashable, Sendable {
        case hi
    }

    @Action mutating func ping() {
        outputs.hi()
    }

    @Action mutating func hello() {
        outputs.hi()
    }
}
