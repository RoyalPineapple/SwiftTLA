import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct P_WL_LC_PNN {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var ms: [MemberID<M_PNN>: M_PNN] = [:]
    private(set) var heard: Set<MemberID<M_PNN>> = []
    @Fair @Action mutating func add(_ id: MemberID<M_PNN>) throws {
        try #when($ms[id] == nil)
        $ms.insert(M_PNN(), forKey: id)
        try $ms[id]?.send(.ring)
    }
    @Outputs(of: \Self.$ms)
    private mutating func memberSaid(_ output: M_PNN.Output, from id: MemberID<M_PNN>) {
        switch output {
        case .done:
            heard.insert(id)
            outputs.heard()
        }
    }
    @Reachable var done: Bool { !heard.isEmpty }
    @Eventually var settles: Bool { !heard.isEmpty }
}

@TLAModel
struct WL_LC_PNN {
    @Linked var p = P_WL_LC_PNN()
    private(set) var heard = false
    private(set) var sentIDs: Set<MemberID<M_PNN>> = []
    @Fair @Action mutating func add(_ id: MemberID<M_PNN>) throws {
        try #when(!sentIDs.contains(id))
        try $p.send(.add(id: id))
        sentIDs.insert(id)
    }
    @Outputs(of: \Self.$p)
    private mutating func parentSaid(_ output: P_WL_LC_PNN.Output) {
        switch output {
        case .heard: heard = true
        }
    }
    @Reachable var done: Bool { heard }
    @Eventually var settles: Bool { heard }
}
