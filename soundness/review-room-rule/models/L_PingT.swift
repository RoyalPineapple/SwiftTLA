import SwiftTLA
import SwiftTLAMacros

/// Plain link, circle: the member waits for room in its outbox, the handler for room in its inbox. Unrelated tick.
@TLAModel
struct L_PingT {
    @Linked var m = M_NNN()
    private(set) var t = false
    @Action mutating func tick() { t = !t }
    @Action mutating func poke() throws { try $m.send(.ring) }
    @Outputs(of: \Self.$m)
    private mutating func memberSaid(_ output: M_NNN.Output) throws {
        switch output {
        case .done: try $m.send(.ring)
        }
    }
}
