import SwiftTLA
import SwiftTLAMacros

/// L_Starve over copies of one id: xs[id] and ys[id] pass rings round; zs[id]'s handler rings both.
@TLAModel
struct C_Starve {
    @Linked var xs: [MemberID<M_NNN>: M_NNN] = [:]
    @Linked var ys: [MemberID<M_NNN>: M_NNN] = [:]
    @Linked var zs: [MemberID<M_NNN>: M_NNN] = [:]
    @Action mutating func add(_ id: MemberID<M_NNN>) throws {
        try #when($xs[id] == nil)
        $xs.insert(M_NNN(), forKey: id)
        $ys.insert(M_NNN(), forKey: id)
        $zs.insert(M_NNN(), forKey: id)
    }
    @Action mutating func pokeX(_ id: MemberID<M_NNN>) throws {
        try #when($xs[id] != nil)
        try $xs[id]?.send(.ring)
    }
    @Action mutating func pokeZ(_ id: MemberID<M_NNN>) throws {
        try #when($zs[id] != nil)
        try $zs[id]?.send(.ring)
    }
    @Outputs(of: \Self.$xs)
    private mutating func xSaid(_ output: M_NNN.Output, from id: MemberID<M_NNN>) throws {
        switch output {
        case .done: try $ys[id]?.send(.ring)
        }
    }
    @Outputs(of: \Self.$ys)
    private mutating func ySaid(_ output: M_NNN.Output, from id: MemberID<M_NNN>) throws {
        switch output {
        case .done: try $xs[id]?.send(.ring)
        }
    }
    @Outputs(of: \Self.$zs)
    private mutating func zSaid(_ output: M_NNN.Output, from id: MemberID<M_NNN>) throws {
        switch output {
        case .done:
            try $xs[id]?.send(.ring)
            try $ys[id]?.send(.ring)
        }
    }
}
