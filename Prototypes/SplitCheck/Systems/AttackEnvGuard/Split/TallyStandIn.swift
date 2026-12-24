// The stand-in is the tally itself (nothing private leaves out; exact copy, no claims).
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct TallyStandIn {
    private(set) var received = 0

    @Action mutating func add() {
        received += 1
    }
}
