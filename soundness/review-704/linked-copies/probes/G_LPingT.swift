import SwiftTLA
import SwiftTLAMacros

/// G_PingT over an ordinary @Linked member.
@TLAModel
struct G_LPingT {
    @Linked var m = M_NNN()
    private(set) var t = false
    @Action mutating func tick() { t = !t }
    @Action mutating func poke() throws {
        try $m.send(.ring)
    }
    @Outputs(of: \Self.$m)
    private mutating func mSaid(_ output: M_NNN.Output) throws {
        switch output {
        case .done: try $m.send(.ring)
        }
    }
}
