import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct Echo {
    @Linked var peer: Echo
    private(set) var n = false
    @Action mutating func ring() throws {
        n = true
        try $peer.send(.ring)
    }
}

/// A member whose required link is its own inbox.
@TLAModel
struct L_Self {
    @Linked var e = Echo(peer: \Self.$e)
    @Action mutating func poke() throws { try $e.send(.ring) }
}
