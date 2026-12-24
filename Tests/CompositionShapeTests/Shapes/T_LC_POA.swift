import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct T_LC_POA {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var svc = Svc()
    @Linked var ms: [MemberID<M_POA>: M_POA] = [:]
    private(set) var heard: Set<MemberID<M_POA>> = []
    @Fair @Action mutating func add(_ id: MemberID<M_POA>) throws {
        try #when($ms[id] == nil)
        $ms.insert(M_POA(svc: \Self.$svc), forKey: id)
        try $ms[id]?.send(.ring)
    }
    @Outputs(of: \Self.$ms)
    private mutating func memberSaid(_ output: M_POA.Output, from id: MemberID<M_POA>) {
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
    @Reachable var done: Bool { !heard.isEmpty }
    @Eventually var settles: Bool { !heard.isEmpty }
}
