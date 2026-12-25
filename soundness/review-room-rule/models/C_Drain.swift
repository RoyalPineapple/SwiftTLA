import SwiftTLA
import SwiftTLAMacros

/// Transient wait over copies (G_Cross2 with tick).
@TLAModel
struct C_Drain {
    @Linked var xs: [MemberID<M_NNN>: M_NNN] = [:]
    @Linked var ys: [MemberID<M_NNN>: M_NNN] = [:]
    private(set) var t = false
    private(set) var heard = false
    @Action mutating func tick() { t = !t }
    @Action mutating func add(_ id: MemberID<M_NNN>) throws {
        try #when($xs[id] == nil && $ys[id] == nil)
        $xs.insert(M_NNN(), forKey: id)
        $ys.insert(M_NNN(), forKey: id)
    }
    @Action mutating func pokeX(_ id: MemberID<M_NNN>) throws {
        try #when($xs[id] != nil)
        try $xs[id]?.send(.ring)
    }
    @Action mutating func pokeY(_ id: MemberID<M_NNN>) throws {
        try #when($ys[id] != nil)
        try $ys[id]?.send(.ring)
    }
    @Outputs(of: \Self.$xs)
    private mutating func xSaid(_ output: M_NNN.Output, from id: MemberID<M_NNN>) throws {
        switch output {
        case .done: try $ys[id]?.send(.ring)
        }
    }
    @Outputs(of: \Self.$ys)
    private mutating func ySaid(_ output: M_NNN.Output, from id: MemberID<M_NNN>) {
        switch output {
        case .done: heard = true
        }
    }
}
