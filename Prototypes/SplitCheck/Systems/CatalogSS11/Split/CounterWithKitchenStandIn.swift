// Written by hand by DESIGN.md's rules from Counter in WaitForVan.swift, with Kitchen replaced by KitchenStandIn.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct CounterWithKitchenStandIn {
    @Linked var kitchen = KitchenStandIn()
    private(set) var out = 0

    @Action mutating func order() throws {
        try #when(out < 2)
        out += 1
        try $kitchen.send(.accept)
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func kitchenSaid(_ call: KitchenStandIn.Call) {
        switch call {
        case .taken: out -= 1
        case .sorry: out -= 1
        }
    }
}
