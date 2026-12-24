// Written by hand by the DESIGN.md rules from Source in Pending.swift, with Relay replaced by RelayStandIn.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SourceWithRelayStandIn {
    @Linked var relay = RelayStandIn()
    private(set) var sent = 0

    @Action mutating func send() throws {
        try #when(sent < 2)
        sent += 1
        try $relay.send(.forward)
    }

    @Invariant var atMostOneInFlight: Bool { pendingDeliveries.count <= 1 }
}
