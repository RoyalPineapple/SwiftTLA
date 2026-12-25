import SwiftTLA
import SwiftTLAMacros

/// G_PingT with a plain linked member: each `done` is answered with another ring from the handler.
@TLAModel
struct L_PingT {
    @Linked var m = M_NNN()
    private(set) var t = false
    @Action mutating func tick() { t = !t }
    @Action mutating func poke() throws {
        try $m.send(.ring)
    }
    @Outputs(of: \Self.$m)
    private mutating func memberSaid(_ output: M_NNN.Output) throws {
        switch output {
        case .done: try $m.send(.ring)
        }
    }
}
