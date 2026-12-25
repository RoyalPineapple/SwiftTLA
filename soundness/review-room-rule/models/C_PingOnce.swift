import SwiftTLA
import SwiftTLAMacros

/// C_PingT whose handler answers only the first done.
@TLAModel
struct C_PingOnce {
    @Linked var ms: [MemberID<M_NNN>: M_NNN] = [:]
    private(set) var t = false
    private(set) var answered = false
    @Action mutating func tick() { t = !t }
    @Action mutating func add(_ id: MemberID<M_NNN>) throws {
        try #when($ms[id] == nil)
        $ms.insert(M_NNN(), forKey: id)
    }
    @Action mutating func poke(_ id: MemberID<M_NNN>) throws {
        try #when($ms[id] != nil)
        try $ms[id]?.send(.ring)
    }
    @Outputs(of: \Self.$ms)
    private mutating func memberSaid(_ output: M_NNN.Output, from id: MemberID<M_NNN>) throws {
        switch output {
        case .done:
            if !answered {
                try $ms[id]?.send(.ring)
                answered = true
            }
        }
    }
}
