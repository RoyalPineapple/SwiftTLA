import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PHC {
    @Linked var ms: [MemberID<M_NNN>: M_NNN] = [:]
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

/// C_PingT one level down, inside an owned holder.
@TLAModel
struct O_CPingT {
    @Owned private(set) var p = PHC()
    private(set) var t = false
    @Action mutating func tick() { t = !t }
    @Action mutating func add(_ id: MemberID<M_NNN>) throws { try p.add(id) }
    @Action mutating func poke(_ id: MemberID<M_NNN>) throws { try p.poke(id) }
}
