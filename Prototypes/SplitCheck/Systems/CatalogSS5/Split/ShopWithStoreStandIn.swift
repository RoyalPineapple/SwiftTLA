// Written by hand by DESIGN.md's rules from Shop in Replay.swift, with Store replaced by StoreStandIn.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ShopWithStoreStandIn {
    @Linked var store = StoreStandIn()
    private(set) var sent = 0
    private(set) var acks = 0
    private(set) var heardTaken = 0

    @Action mutating func send() throws {
        try #when(sent < 2)
        sent += 1
        try $store.send(.job)
    }

    @Outputs(of: \Self.$store)
    private mutating func storeSaid(_ output: StoreStandIn.Output) {
        switch output {
        case .ack(let taken):
            acks += 1
            heardTaken = taken
        }
    }

    @Invariant var sentTwiceTakenOnce: Bool { heardTaken <= 1 }
}
