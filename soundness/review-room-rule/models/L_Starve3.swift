import SwiftTLA
import SwiftTLAMacros

/// a and b pass rings round a ring of four mailboxes (a_in, a_out, b_in, b_out). At most three rings ever enter it,
/// so it never fills and never stops. With three rings in it, a's and b's inboxes are never both empty, so c's done
/// (whose handler taps both, and room comes first) is never taken. Taps make no output, so they add no rings.
@TLAModel
struct L_Starve3 {
    @Linked var a = M_Tap()
    @Linked var b = M_Tap()
    @Linked var c = M_NNN()
    private(set) var rings = 0
    @Action mutating func pokeA() throws {
        try #when(rings < 3)
        rings += 1
        try $a.send(.ring)
    }
    @Action mutating func pokeC() throws { try $c.send(.ring) }
    @Outputs(of: \Self.$a)
    private mutating func aSaid(_ output: M_Tap.Output) throws {
        switch output {
        case .done: try $b.send(.ring)
        }
    }
    @Outputs(of: \Self.$b)
    private mutating func bSaid(_ output: M_Tap.Output) throws {
        switch output {
        case .done: try $a.send(.ring)
        }
    }
    @Outputs(of: \Self.$c)
    private mutating func cSaid(_ output: M_NNN.Output) throws {
        switch output {
        case .done:
            try $a.send(.tap)
            try $b.send(.tap)
        }
    }
}
