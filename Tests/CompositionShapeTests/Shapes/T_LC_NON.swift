import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct T_LC_NON {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var ms: [MemberID<M_NON>: M_NON] = [:]
    private(set) var heard: Set<MemberID<M_NON>> = []
    @Fair @Action mutating func add(_ id: MemberID<M_NON>) throws {
        try #when($ms[id] == nil)
        $ms.insert(M_NON(), forKey: id)
        try $ms[id]?.send(.ring)
    }
    @Outputs(of: \Self.$ms)
    private mutating func memberSaid(_ output: M_NON.Output, from id: MemberID<M_NON>) {
        switch output {
        case .done:
            heard.insert(id)
            outputs.heard()
        }
    }
    @Reachable var done: Bool { !heard.isEmpty }
    @Eventually var settles: Bool { !heard.isEmpty }
}
