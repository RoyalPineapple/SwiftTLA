import SwiftTLA
import SwiftTLAMacros

/// Copies whose handler rings ms[id] while `first`, else ys[id]; tick flips `first`. A circle on ms[id] clears when
/// tick points the handler at ys[id].
@TLAModel
struct C_Target {
    @Linked var ms: [MemberID<M_NNN>: M_NNN] = [:]
    @Linked var ys: [MemberID<M_NNN>: M_NNN] = [:]
    private(set) var first = true
    private(set) var heard = false
    @Action mutating func tick() { first = !first }
    @Action mutating func add(_ id: MemberID<M_NNN>) throws {
        try #when($ms[id] == nil)
        $ms.insert(M_NNN(), forKey: id)
        $ys.insert(M_NNN(), forKey: id)
    }
    @Action mutating func poke(_ id: MemberID<M_NNN>) throws {
        try #when($ms[id] != nil)
        try $ms[id]?.send(.ring)
    }
    @Outputs(of: \Self.$ms)
    private mutating func memberSaid(_ output: M_NNN.Output, from id: MemberID<M_NNN>) throws {
        switch output {
        case .done:
            if first {
                try $ms[id]?.send(.ring)
            } else {
                try $ys[id]?.send(.ring)
            }
        }
    }
    @Outputs(of: \Self.$ys)
    private mutating func ySaid(_ output: M_NNN.Output, from id: MemberID<M_NNN>) {
        switch output {
        case .done: heard = true
        }
    }
}
