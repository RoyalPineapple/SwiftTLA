import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct AdderWithTallyStandIn {
    @Linked var tally = TallyStandIn()
    private(set) var count = 0

    @Action mutating func call() throws {
        try #when(count < 2)
        count += 1
        try $tally.send(.add)
    }
}
