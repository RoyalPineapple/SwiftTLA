import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct P_WO_O1_PLN {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Owned private(set) var m = M_PLN()
    private(set) var sent = false
    private(set) var heard = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        try m.ring()
        sent = true
    }
    @Outputs(of: \Self.m)
    private mutating func memberSaid(_ output: M_PLN.Output) {
        switch output {
        case .done:
            heard = true
            outputs.heard()
        }
    }
    @Reachable var done: Bool { heard }
    @Eventually var settles: Bool { heard }
}

@TLAModel
struct WO_O1_PLN {
    @Owned private(set) var p = P_WO_O1_PLN()
    private(set) var heard = false
    private(set) var sent = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        try p.ring()
        sent = true
    }
    @Outputs(of: \Self.p)
    private mutating func parentSaid(_ output: P_WO_O1_PLN.Output) {
        switch output {
        case .heard: heard = true
        }
    }
    @Reachable var done: Bool { heard }
    @Eventually var settles: Bool { heard }
}
