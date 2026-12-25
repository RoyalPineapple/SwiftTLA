import SwiftTLA
import SwiftTLAMacros

/// Copies circle (G_PingT): each copy's done makes the handler ring the same copy. Unrelated tick.
@TLAModel
struct C_Remove {
    @Linked var ms: [MemberID<M_NNN>: M_NNN] = [:]
    private(set) var t = false
    @Action mutating func tick() { t = !t }
    @Action mutating func remove(_ id: MemberID<M_NNN>) throws {
        try #when($ms[id] != nil)
        $ms.removeValue(forKey: id)
    }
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
        case .done: try $ms[id]?.send(.ring)
        }
    }
}
