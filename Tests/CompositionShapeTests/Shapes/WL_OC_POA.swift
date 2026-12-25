import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct P_WL_OC_POA {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var svc = Svc()
    @Owned private(set) var ms: [MemberID<M_POA>: M_POA] = [:]
    private(set) var heard: Set<MemberID<M_POA>> = []
    @Fair @Action mutating func add(_ id: MemberID<M_POA>) throws {
        try #when(ms[id] == nil)
        ms[id] = M_POA(svc: \Self.$svc)
        ms[id]?.ring()
    }
    @Outputs(of: \Self.ms)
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

@TLAModel
struct WL_OC_POA {
    @Linked var p = P_WL_OC_POA()
    private(set) var heard = false
    private(set) var sentIDs: Set<MemberID<M_POA>> = []
    @Fair @Action mutating func add(_ id: MemberID<M_POA>) throws {
        try #when(!sentIDs.contains(id))
        try $p.send(.add(id: id))
        sentIDs.insert(id)
    }
    @Outputs(of: \Self.$p)
    private mutating func parentSaid(_ output: P_WL_OC_POA.Output) {
        switch output {
        case .heard: heard = true
        }
    }
    @Reachable var done: Bool { heard }
    @Eventually var settles: Bool { heard }
}
