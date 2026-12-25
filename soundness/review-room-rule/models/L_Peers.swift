import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PeerA {
    @Linked var peer: PeerB
    @Action mutating func ring() throws { try $peer.send(.ring) }
}

@TLAModel
struct PeerB {
    @Linked var peer: PeerA
    @Action mutating func ring() throws { try $peer.send(.ring) }
}

/// Two members each linked to the other's inbox.
@TLAModel
struct L_Peers {
    @Linked var a = PeerA(peer: \Self.$b)
    @Linked var b = PeerB(peer: \Self.$a)
    private(set) var t = false
    @Action mutating func tick() { t = !t }
    @Action mutating func pokeA() throws { try $a.send(.ring) }
    @Action mutating func pokeB() throws { try $b.send(.ring) }
}
