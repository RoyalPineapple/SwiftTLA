import SwiftTLA
import SwiftTLAMacros

// Two holders of linked copies from the break-test of linked copies (project files
// soundness/review-linked-copies/models), each the case a finding turned on.

/// A send to a copy the step did not insert: `poke` waits for room in the copy's inbox.
@TLAModel
struct H_Poke {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var ms: [MemberID<M_NNN>: M_NNN] = [:]
    private(set) var heard: Set<MemberID<M_NNN>> = []
    @Action mutating func add(_ id: MemberID<M_NNN>) throws {
        try #when($ms[id] == nil)
        $ms.insert(M_NNN(), forKey: id)
    }
    @Action mutating func poke(_ id: MemberID<M_NNN>) throws {
        try #when($ms[id] != nil)
        try $ms[id]?.send(.ring)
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

/// A copy that awaits the service, removed and inserted again while its call is open: the answer to the removed copy
/// goes to no one.
@TLAModel
struct H_Ask {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var svc = Svc()
    @Linked var ms: [MemberID<M_PNA>: M_PNA] = [:]
    private(set) var heard: Set<MemberID<M_PNA>> = []
    private(set) var cycles = 0
    @Action mutating func add(_ id: MemberID<M_PNA>) throws {
        try #when($ms[id] == nil)
        $ms.insert(M_PNA(svc: \Self.$svc), forKey: id)
        try $ms[id]?.send(.ring)
    }
    @Action mutating func cycle(_ id: MemberID<M_PNA>) throws {
        try #when($ms[id] != nil && cycles < 1)
        $ms.removeValue(forKey: id)
        $ms.insert(M_PNA(svc: \Self.$svc), forKey: id)
        cycles += 1
    }
    @Outputs(of: \Self.$ms)
    private mutating func memberSaid(_ output: M_PNA.Output, from id: MemberID<M_PNA>) {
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
}

/// Each `done` from a copy sends it another ring from the handler: the copy waits for room in its outbox while the
/// handler waits for room in the copy's inbox, a circle no step can break; `tick` keeps the system from stopping.
@TLAModel
struct G_PingT {
    @Linked var ms: [MemberID<M_NNN>: M_NNN] = [:]
    private(set) var t = false
    @Action mutating func tick() { t = !t }
    @Action mutating func add(_ id: MemberID<M_NNN>) throws {
        try #when($ms[id] == nil)
        $ms.insert(M_NNN(), forKey: id)
    }
    @Action mutating func poke(_ id: MemberID<M_NNN>) throws {
        try #when($ms[id] != nil)
        try $ms[id]?.send(.ring)
    }
    @Outputs(of: \Self.$ms)
    private mutating func memberSaid(_ output: M_NNN.Output, from id: MemberID<M_NNN>) throws {
        switch output {
        case .done: try $ms[id]?.send(.ring)
        }
    }
}
