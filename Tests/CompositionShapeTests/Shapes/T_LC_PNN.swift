import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct T_LC_PNN {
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
