import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct Adder2WithTally2StandIn {
    @Linked var tally = Tally2StandIn()
    private(set) var count = 0
    private(set) var heardAck = false

    @Action mutating func call() throws {
        try #when(count < 2)
        count += 1
        try $tally.send(.add)
    }

    @Outputs(of: \Self.$tally)
    private mutating func tallySaid(_ output: Tally2StandIn.Output) {
        switch output {
        case .ack: heardAck = true
        }
    }
}
