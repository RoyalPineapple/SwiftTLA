// Written by hand by DESIGN.md's rules from Counter in ReqReply.swift, with Kitchen replaced by KitchenStandIn.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct CounterWithKitchenStandIn {
    @Linked var kitchen = KitchenStandIn()
    private(set) var waiting = 0
    private(set) var answeredParity = false

    @Fair @Action mutating func order() throws {
        try #when(waiting < 2)
        waiting += 1
        try $kitchen.send(.order)
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func kitchenSaid(_ call: KitchenStandIn.Call) {
        switch call {
        case .taken:
            waiting -= 1
            answeredParity = !answeredParity
        case .sorry:
            waiting -= 1
            answeredParity = !answeredParity
        }
    }

    @AlwaysEventually var everyOrderAnswered: TotalMap<Bool, Bool> {
        TotalMap(keys: [false, true]) { parity in answeredParity != parity }
    }
}
