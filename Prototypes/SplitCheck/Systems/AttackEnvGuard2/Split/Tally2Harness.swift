// R5 harness, except PLANTED: the environment sends at most once (its send reads its own state).
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct Tally2Harness {
    @Linked(capacity: 1) var tally = Tally2()
    private(set) var sentOnce = false

    @Action mutating func sendAdd() throws {
        try #when(!sentOnce)
        sentOnce = true
        try $tally.send(.add)
    }

    @Action mutating func afterRefusal() throws {
        try #when(true)
    }

    @Outputs(of: \Self.$tally)
    private mutating func tallySaid(_ output: Tally2.Output) throws {
        switch output {
        case .ack: try #when(true)
        }
    }
}
