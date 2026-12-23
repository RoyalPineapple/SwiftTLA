import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct T_LC_NLN {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var ms: [MemberID<M_NLN>: M_NLN] = [:]
    private(set) var heard: Set<MemberID<M_NLN>> = []
    @Fair @Action mutating func add(_ id: MemberID<M_NLN>) throws {
        try #when($ms[id] == nil)
        $ms.insert(M_NLN(), forKey: id)
        try $ms[id]?.send(.ring)
    }
    @Outputs(of: \Self.$ms)
    private mutating func memberSaid(_ output: M_NLN.Output, from id: MemberID<M_NLN>) {
        switch output {
        case .done:
            heard.insert(id)
            outputs.heard()
        }
    }
    @Reachable var done: Bool { !heard.isEmpty }
    @Eventually var settles: Bool { !heard.isEmpty }
}
