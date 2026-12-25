import SwiftTLA
import SwiftTLAMacros

/// C_PingT whose handler answers only while `on`.
@TLAModel
struct C_Cond {
    @Linked var ms: [MemberID<M_NNN>: M_NNN] = [:]
    private(set) var on = true
    @Action mutating func tick() { on = !on }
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
            if on { try $ms[id]?.send(.ring) }
        }
    }
}
