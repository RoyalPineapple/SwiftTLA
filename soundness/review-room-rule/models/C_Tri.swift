import SwiftTLA
import SwiftTLAMacros

/// Three copy families in a circle, copy by copy: xs[id] -> ys[id] -> zs[id] -> xs[id].
@TLAModel
struct C_Tri {
    @Linked var xs: [MemberID<M_NNN>: M_NNN] = [:]
    @Linked var ys: [MemberID<M_NNN>: M_NNN] = [:]
    @Linked var zs: [MemberID<M_NNN>: M_NNN] = [:]
    private(set) var t = false
    @Action mutating func tick() { t = !t }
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
    @Outputs(of: \Self.$xs)
    private mutating func xSaid(_ output: M_NNN.Output, from id: MemberID<M_NNN>) throws {
        switch output {
        case .done: try $ys[id]?.send(.ring)
        }
    }
    @Outputs(of: \Self.$ys)
    private mutating func ySaid(_ output: M_NNN.Output, from id: MemberID<M_NNN>) throws {
        switch output {
        case .done: try $zs[id]?.send(.ring)
        }
    }
    @Outputs(of: \Self.$zs)
    private mutating func zSaid(_ output: M_NNN.Output, from id: MemberID<M_NNN>) throws {
        switch output {
        case .done: try $xs[id]?.send(.ring)
        }
    }
}
