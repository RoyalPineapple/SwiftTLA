// Unfair twins of the owned shapes with a member process: the member's one step is `@Unfair`, so nothing promises
// that the member ever answers, and the holder's `settles` breaks. TLC agrees on each twin's export: the member's
// `WF_vars(m_finish)` is gone from `Spec`, and `settles` is violated; on the shape itself it holds.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct M_PNN_Unfair {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    @Action mutating func ring() {
        rung = true
    }
    @Process private static func run() async throws {
        try await finish()
    }
    @Unfair @Step private mutating func finish() throws {
        try #when(rung)
        outputs.done()
    }
}

@TLAModel
struct T_O1_PNN_Unfair {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Owned private(set) var m = M_PNN_Unfair()
    private(set) var sent = false
    private(set) var heard = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        m.ring()
        sent = true
    }
    @Outputs(of: \Self.m)
    private mutating func memberSaid(_ output: M_PNN_Unfair.Output) {
        switch output {
        case .done:
            heard = true
            outputs.heard()
        }
    }
    @Eventually var settles: Bool { heard }
}

@TLAModel
struct WO_O1_PNN_Unfair {
    @Owned private(set) var p = T_O1_PNN_Unfair()
    private(set) var heard = false
    private(set) var sent = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        try p.ring()
        sent = true
    }
    @Outputs(of: \Self.p)
    private mutating func parentSaid(_ output: T_O1_PNN_Unfair.Output) {
        switch output {
        case .heard: heard = true
        }
    }
    @Eventually var settles: Bool { heard }
}

@TLAModel
struct T_OC_PNN_Unfair {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Owned private(set) var ms: [MemberID<M_PNN_Unfair>: M_PNN_Unfair] = [:]
    private(set) var heard: Set<MemberID<M_PNN_Unfair>> = []
    @Fair @Action mutating func add(_ id: MemberID<M_PNN_Unfair>) throws {
        try #when(ms[id] == nil)
        ms[id] = M_PNN_Unfair()
        ms[id]?.ring()
    }
    @Outputs(of: \Self.ms)
    private mutating func memberSaid(_ output: M_PNN_Unfair.Output, from id: MemberID<M_PNN_Unfair>) {
        switch output {
        case .done:
            heard.insert(id)
            outputs.heard()
        }
    }
    @Eventually var settles: Bool { !heard.isEmpty }
}
