import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct C_BusyForever {
    @Linked var ms: [MemberID<M_Busy>: M_Busy] = [:]
    private(set) var heard = false
    @Action mutating func add(_ id: MemberID<M_Busy>) throws {
        try #when($ms[id] == nil)
        $ms.insert(M_Busy(), forKey: id)
    }
    @Action mutating func poke(_ id: MemberID<M_Busy>) throws {
        try #when($ms[id] != nil)
        try $ms[id]?.send(.ring)
    }
    @Outputs(of: \Self.$ms)
    private mutating func memberSaid(_ output: M_Busy.Output, from id: MemberID<M_Busy>) {
        switch output {
        case .done: heard = true
        }
    }
}
