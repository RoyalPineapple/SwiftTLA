import SwiftTLA
import SwiftTLAMacros

/// L_PingT whose handler answers only the first done, so every run that does not jam goes idle; two pokes can jam it.
@TLAModel
struct L_PingOnce {
    @Linked var m = M_NNN()
    private(set) var t = false
    private(set) var answered = false
    @Action mutating func tick() { t = !t }
    @Action mutating func poke() throws { try $m.send(.ring) }
    @Outputs(of: \Self.$m)
    private mutating func memberSaid(_ output: M_NNN.Output) throws {
        switch output {
        case .done:
            if !answered {
                answered = true
                try $m.send(.ring)
            }
        }
    }
}
