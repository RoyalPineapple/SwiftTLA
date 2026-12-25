import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PH {
    @Linked var m = M_NNN()
    @Action mutating func poke() throws { try $m.send(.ring) }
    @Outputs(of: \Self.$m)
    private mutating func memberSaid(_ output: M_NNN.Output) throws {
        switch output {
        case .done: try $m.send(.ring)
        }
    }
}

/// L_PingT one level down: the circle is in an owned member's linked member.
@TLAModel
struct O_PingT {
    @Owned private(set) var p = PH()
    private(set) var t = false
    @Action mutating func tick() { t = !t }
    @Action mutating func poke() throws { try p.poke() }
}
