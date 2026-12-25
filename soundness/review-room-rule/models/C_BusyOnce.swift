import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct C_BusyOnce {
    @Linked var ms: [MemberID<M_Once>: M_Once] = [:]
    private(set) var t = false
    @Action mutating func tick() { t = !t }
    @Action mutating func add(_ id: MemberID<M_Once>) throws {
        try #when($ms[id] == nil)
        $ms.insert(M_Once(), forKey: id)
    }
    @Action mutating func poke(_ id: MemberID<M_Once>) throws {
        try #when($ms[id] != nil)
        try $ms[id]?.send(.ring)
    }
    @Outputs(of: \Self.$ms)
    private mutating func memberSaid(_ output: M_Once.Output, from id: MemberID<M_Once>) throws {
        switch output {
        case .done: try $ms[id]?.send(.ring)
        }
    }
}
