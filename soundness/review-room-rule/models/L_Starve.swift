import SwiftTLA
import SwiftTLAMacros

/// a and b pass rings round a ring of four mailboxes. With three rings in it, a's and b's inboxes are never both
/// empty, so c's done (whose handler sends to both) is never taken, while the ring never stops.
@TLAModel
struct L_Starve {
    @Linked var a = M_NNN()
    @Linked var b = M_NNN()
    @Linked var c = M_NNN()
    @Action mutating func pokeA() throws { try $a.send(.ring) }
    @Action mutating func pokeC() throws { try $c.send(.ring) }
    @Outputs(of: \Self.$a)
    private mutating func aSaid(_ output: M_NNN.Output) throws {
        switch output {
        case .done: try $b.send(.ring)
        }
    }
    @Outputs(of: \Self.$b)
    private mutating func bSaid(_ output: M_NNN.Output) throws {
        switch output {
        case .done: try $a.send(.ring)
        }
    }
    @Outputs(of: \Self.$c)
    private mutating func cSaid(_ output: M_NNN.Output) throws {
        switch output {
        case .done:
            try $a.send(.ring)
            try $b.send(.ring)
        }
    }
}
