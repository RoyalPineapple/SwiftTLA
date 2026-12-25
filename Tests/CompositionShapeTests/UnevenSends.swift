import SwiftTLA
import SwiftTLAMacros

/// A member whose two actions send differently: `ring` sends to `svc`, `unlock` sends nothing.
@TLAModel
struct M_Uneven {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    private(set) var unlocked = false
    @Linked var svc: Svc
    @Action mutating func ring() throws {
        try $svc.send(.ping)
        rung = true
        outputs.done()
    }
    @Action mutating func unlock() {
        unlocked = true
    }
}

/// T_LC_NNS whose copies also take `unlock`, which sends nothing. A copy's `unlock` needs no room in `svc`'s inbox, so
/// it runs while that inbox is full, in `#check`, in TLC and in the app alike.
@TLAModel
struct T_LC_Uneven {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var svc = Svc()
    @Linked var ms: [MemberID<M_Uneven>: M_Uneven] = [:]
    private(set) var heard: Set<MemberID<M_Uneven>> = []
    private(set) var unlocking: Set<MemberID<M_Uneven>> = []
    private(set) var ponged = false
    @Fair @Action mutating func add(_ id: MemberID<M_Uneven>) throws {
        try #when($ms[id] == nil)
        $ms.insert(M_Uneven(svc: \Self.$svc), forKey: id)
        try $ms[id]?.send(.ring)
    }
    @Action mutating func unlock(_ id: MemberID<M_Uneven>) throws {
        try #when($ms[id] != nil && !unlocking.contains(id))
        try $ms[id]?.send(.unlock)
        unlocking.insert(id)
    }
    @Outputs(of: \Self.$ms)
    private mutating func memberSaid(_ output: M_Uneven.Output, from id: MemberID<M_Uneven>) {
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
}
