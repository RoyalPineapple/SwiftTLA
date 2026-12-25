import SwiftTLA
import SwiftTLAMacros

/// T_OC_NNS with `close(_ id:)`: an owned copy given `svc` at its insertion is removed, while its `ping` may still wait
/// in `svc`'s inbox. A closed id is not used again.
@TLAModel
struct T_OC_CloseNNS {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var svc = Svc()
    @Owned private(set) var ms: [MemberID<M_NNS>: M_NNS] = [:]
    private(set) var heard: Set<MemberID<M_NNS>> = []
    private(set) var closed: Set<MemberID<M_NNS>> = []
    private(set) var ponged = false
    @Fair @Action mutating func add(_ id: MemberID<M_NNS>) throws {
        try #when(ms[id] == nil && !closed.contains(id))
        ms[id] = M_NNS(svc: \Self.$svc)
        try ms[id]?.ring()
    }
    @Action mutating func close(_ id: MemberID<M_NNS>) throws {
        try #when(ms[id] != nil)
        ms[id] = nil
        closed.insert(id)
    }
    @Outputs(of: \Self.ms)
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
}

/// T_OC_PNA with `close(_ id:)`: an owned copy whose process awaits `svc.ask()` is removed, perhaps with the question in
/// `svc`'s inbox or the answer in its outbox. The answer is retired with the copy and reaches no one.
@TLAModel
struct T_OC_ClosePNA {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var svc = Svc()
    @Owned private(set) var ms: [MemberID<M_PNA>: M_PNA] = [:]
    private(set) var heard: Set<MemberID<M_PNA>> = []
    private(set) var closed: Set<MemberID<M_PNA>> = []
    @Fair @Action mutating func add(_ id: MemberID<M_PNA>) throws {
        try #when(ms[id] == nil && !closed.contains(id))
        ms[id] = M_PNA(svc: \Self.$svc)
        try ms[id]?.ring()
    }
    @Action mutating func close(_ id: MemberID<M_PNA>) throws {
        try #when(ms[id] != nil)
        ms[id] = nil
        closed.insert(id)
    }
    @Outputs(of: \Self.ms)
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
