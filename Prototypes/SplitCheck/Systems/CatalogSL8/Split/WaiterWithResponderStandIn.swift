// Written by hand by DESIGN.md's rules from Waiter in OneWay.swift, with Responder replaced by ResponderStandIn.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct WaiterWithResponderStandIn {
    @Linked var responder = ResponderStandIn()
    private(set) var heard = false
    private(set) var sent = false

    /// A process step in the TLA+; SwiftTLA sends from an action of a model with members.
    @Fair @Action mutating func sendDone() throws {
        try #when(heard && !sent)
        sent = true
        try $responder.send(.done)
    }

    @Outputs(of: \Self.$responder)
    private mutating func responderSaid(_ output: ResponderStandIn.Output) {
        switch output {
        case .go: heard = true
        }
    }

    @Eventually var eventuallySent: Bool { sent }
}
