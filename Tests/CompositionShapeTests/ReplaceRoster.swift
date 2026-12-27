import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ReplaceRoster {
    @Outputs enum Output: Hashable, Sendable { case answered }
    @Owned private(set) var ms: [MemberID<M_PNN>: M_PNN] = [:]
    @Owned private(set) var standby: [MemberID<M_PNN>: M_PNN] = [:]
    private(set) var heard: Set<MemberID<M_PNN>> = []

    @Action mutating func insert(_ id: MemberID<M_PNN>) throws {
        try #when(ms[id] == nil)
        ms[id] = M_PNN()
    }

    @Action mutating func replace(_ old: MemberID<M_PNN>, _ new: MemberID<M_PNN>) throws {
        try #when(ms[old] != nil && standby[new] == nil)
        ms[old] = nil
        standby[new] = M_PNN()
        standby[new]?.ring()
    }

    @Action mutating func ring(_ id: MemberID<M_PNN>) throws {
        try #when(ms[id] != nil)
        ms[id]?.ring()
    }

    @Action mutating func remove(_ id: MemberID<M_PNN>) throws {
        try #when(ms[id] != nil)
        ms[id] = nil
    }

    @Outputs(of: \Self.ms)
    private mutating func heardFrom(_ output: M_PNN.Output, from id: MemberID<M_PNN>) {
        switch output {
        case .done:
            heard.insert(id)
            outputs.answered()
        }
    }

    @Outputs(of: \Self.standby)
    private mutating func heardStandby(_ output: M_PNN.Output, from id: MemberID<M_PNN>) {
        switch output {
        case .done:
            heard.insert(id)
            outputs.answered()
        }
    }
}
