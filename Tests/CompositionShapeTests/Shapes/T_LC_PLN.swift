import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct T_LC_PLN {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var ms: [MemberID<M_PLN>: M_PLN] = [:]
    private(set) var heard: Set<MemberID<M_PLN>> = []
    @Fair @Action mutating func add(_ id: MemberID<M_PLN>) throws {
        try #when($ms[id] == nil)
        $ms.insert(M_PLN(), forKey: id)
        try $ms[id]?.send(.ring)
    }
    @Outputs(of: \Self.$ms)
    private mutating func memberSaid(_ output: M_PLN.Output, from id: MemberID<M_PLN>) {
        switch output {
        case .done:
            heard.insert(id)
            outputs.heard()
        }
    }
    @Reachable var done: Bool { !heard.isEmpty }
    @Eventually var settles: Bool { !heard.isEmpty }
}
