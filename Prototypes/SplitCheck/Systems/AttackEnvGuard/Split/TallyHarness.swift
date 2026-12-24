// PLANTED harness bug (or DESIGN.md's suggestion "it should send only what D allows" done with the harness's own
// state): the environment sends at most once. P3 must fail; it does not.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct TallyHarness {
    @Linked(capacity: 1) var tally = Tally()
    private(set) var sentOnce = false

    @Action mutating func sendAdd() throws {
        try #when(!sentOnce)
        sentOnce = true
        try $tally.send(.add)
    }

    @Action mutating func afterRefusal() throws {
        try #when(true)
    }
}
