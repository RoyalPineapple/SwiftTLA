import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct H_Ask2 {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var svc = Svc()
    @Linked var ms: [MemberID<M_PNA>: M_PNA] = [:]
    private(set) var heard: Set<MemberID<M_PNA>> = []
    private(set) var cycles = 0
    @Action mutating func add(_ id: MemberID<M_PNA>) throws {
        try #when($ms[id] == nil)
        $ms.insert(M_PNA(svc: \Self.$svc), forKey: id)
        try $ms[id]?.send(.ring)
    }
    @Action mutating func cycle(_ id: MemberID<M_PNA>) throws {
        try #when($ms[id] != nil && cycles < 2)
        $ms.removeValue(forKey: id)
        $ms.insert(M_PNA(svc: \Self.$svc), forKey: id)
        cycles += 1
    }
    @Outputs(of: \Self.$ms)
    private mutating func memberSaid(_ output: M_PNA.Output, from id: MemberID<M_PNA>) {
        switch output {
        case .done:
            heard.insert(id)
            outputs.heard()
        }
    }
    @Outputs(of: \Self.$svc)
    private mutating func svcSaid(_ output: Svc.Output) {
        switch output {
        case .pong: break
        }
    }
}
