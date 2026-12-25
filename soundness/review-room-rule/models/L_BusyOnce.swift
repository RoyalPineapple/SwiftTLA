import SwiftTLA
import SwiftTLAMacros

/// L_PingT whose member is busy (an owned worker's one step) before it takes its first input.
@TLAModel
struct L_BusyOnce {
    @Linked var m = M_Once()
    private(set) var t = false
    @Action mutating func tick() { t = !t }
    @Action mutating func poke() throws { try $m.send(.ring) }
    @Outputs(of: \Self.$m)
    private mutating func memberSaid(_ output: M_Once.Output) throws {
        switch output {
        case .done: try $m.send(.ring)
        }
    }
}
