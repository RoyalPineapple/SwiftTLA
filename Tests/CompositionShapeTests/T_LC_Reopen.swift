import SwiftTLA
import SwiftTLAMacros

/// T_LC_NNN with a copy removed and inserted again under the same id in one step, once: the copy starts fresh, and
/// whatever waited in its inbox or outbox goes with the copy it was for.
@TLAModel
struct T_LC_Reopen {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var ms: [MemberID<M_NNN>: M_NNN] = [:]
    private(set) var heard: Set<MemberID<M_NNN>> = []
    private(set) var reopened = false
    @Fair @Action mutating func add(_ id: MemberID<M_NNN>) throws {
        try #when($ms[id] == nil)
        $ms.insert(M_NNN(), forKey: id)
        try $ms[id]?.send(.ring)
    }
    @Action mutating func reopen(_ id: MemberID<M_NNN>) throws {
        try #when($ms[id] != nil && !reopened)
        $ms.removeValue(forKey: id)
        $ms.insert(M_NNN(), forKey: id)
        try $ms[id]?.send(.ring)
        reopened = true
    }
    @Outputs(of: \Self.$ms)
    private mutating func memberSaid(_ output: M_NNN.Output, from id: MemberID<M_NNN>) {
        switch output {
        case .done:
            heard.insert(id)
            outputs.heard()
        }
    }
}
