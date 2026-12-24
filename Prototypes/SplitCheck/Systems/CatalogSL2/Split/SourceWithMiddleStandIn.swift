// Written by hand by DESIGN.md's rules from Source in Chain.swift, with Middle replaced by MiddleStandIn.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SourceWithMiddleStandIn {
    @Linked var middle = MiddleStandIn()
    private(set) var count = 0

    /// A process step in the TLA+ (SendA, weakly fair); SwiftTLA sends from an action of a model with members.
    @Fair @Action mutating func sendOne() throws {
        try #when(count < 2)
        count += 1
        try $middle.send(.pass)
    }

    @Eventually var bothLeft: Bool { count == 2 && pendingDeliveries.isEmpty }
}
