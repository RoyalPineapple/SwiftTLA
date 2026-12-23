import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct T_LC_NOS {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var svc = Svc()
    @Linked var ms: [MemberID<M_NOS>: M_NOS] = [:]
    private(set) var heard: Set<MemberID<M_NOS>> = []
    private(set) var ponged = false
    @Fair @Action mutating func add(_ id: MemberID<M_NOS>) throws {
        try #when($ms[id] == nil)
        $ms.insert(M_NOS(svc: \Self.$svc), forKey: id)
        try $ms[id]?.send(.ring)
    }
    @Outputs(of: \Self.$ms)
    private mutating func memberSaid(_ output: M_NOS.Output, from id: MemberID<M_NOS>) {
        switch output {
        case .done:
            heard.insert(id)
            outputs.heard()
        }
    }
    @Outputs(of: \Self.$svc)
    private mutating func svcSaid(_ output: Svc.Output) {
        switch output {
        case .pong: ponged = true
        }
    }
    @Reachable var done: Bool { !heard.isEmpty && ponged }
    @Eventually var settles: Bool { !heard.isEmpty && ponged }
}
