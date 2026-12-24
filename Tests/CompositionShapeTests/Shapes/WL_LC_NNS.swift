import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct P_WL_LC_NNS {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var svc = Svc()
    @Linked var ms: [MemberID<M_NNS>: M_NNS] = [:]
    private(set) var heard: Set<MemberID<M_NNS>> = []
    private(set) var ponged = false
    @Fair @Action mutating func add(_ id: MemberID<M_NNS>) throws {
        try #when($ms[id] == nil)
        $ms.insert(M_NNS(svc: \Self.$svc), forKey: id)
        try $ms[id]?.send(.ring)
    }
    @Outputs(of: \Self.$ms)
    private mutating func memberSaid(_ output: M_NNS.Output, from id: MemberID<M_NNS>) {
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

@TLAModel
struct WL_LC_NNS {
    @Linked var p = P_WL_LC_NNS()
    private(set) var heard = false
    private(set) var sentIDs: Set<MemberID<M_NNS>> = []
    @Fair @Action mutating func add(_ id: MemberID<M_NNS>) throws {
        try #when(!sentIDs.contains(id))
        try $p.send(.add(id: id))
        sentIDs.insert(id)
    }
    @Outputs(of: \Self.$p)
    private mutating func parentSaid(_ output: P_WL_LC_NNS.Output) {
        switch output {
        case .heard: heard = true
        }
    }
    @Reachable var done: Bool { heard }
    @Eventually var settles: Bool { heard }
}
