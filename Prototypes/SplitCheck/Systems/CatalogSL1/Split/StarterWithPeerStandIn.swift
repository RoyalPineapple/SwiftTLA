// Written by hand by DESIGN.md's rules from Starter in MutualWait.swift, with Peer replaced by PeerStandIn.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct StarterWithPeerStandIn {
    @Linked var peer = PeerStandIn()
    private(set) var heard = false
    private(set) var sent = false

    /// A process step in the TLA+; SwiftTLA sends from an action of a model with members.
    @Fair @Action mutating func sendGo() throws {
        try #when(heard && !sent)
        sent = true
        try $peer.send(.go)
    }

    @Outputs(of: \Self.$peer)
    private mutating func peerSaid(_ output: PeerStandIn.Output) {
        switch output {
        case .go: heard = true
        }
    }

    @Eventually var eventuallySent: Bool { sent }
}
