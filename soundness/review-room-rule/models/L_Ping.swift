import SwiftTLA
import SwiftTLAMacros

/// L_PingT without tick.
@TLAModel
struct L_Ping {
    @Linked var m = M_NNN()
    @Action mutating func poke() throws { try $m.send(.ring) }
    @Outputs(of: \Self.$m)
    private mutating func memberSaid(_ output: M_NNN.Output) throws {
        switch output {
        case .done: try $m.send(.ring)
        }
    }
}
