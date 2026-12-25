import SwiftTLA
import SwiftTLAMacros

/// L_PingT whose handler answers only while `on`; tick flips `on`. Room first reserves for the send either way.
@TLAModel
struct L_Cond {
    @Linked var m = M_NNN()
    private(set) var on = true
    @Action mutating func tick() { on = !on }
    @Action mutating func poke() throws { try $m.send(.ring) }
    @Outputs(of: \Self.$m)
    private mutating func memberSaid(_ output: M_NNN.Output) throws {
        switch output {
        case .done:
            if on { try $m.send(.ring) }
        }
    }
}
