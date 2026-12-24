import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct P_WO_L1_POS {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var svc = Svc()
    @Linked var m = M_POS(svc: \Self.$svc)
    private(set) var sent = false
    private(set) var heard = false
    private(set) var ponged = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        try $m.send(.ring)
        sent = true
    }
    @Outputs(of: \Self.$m)
    private mutating func memberSaid(_ output: M_POS.Output) {
        switch output {
        case .done:
            heard = true
            outputs.heard()
        }
    }
    @Outputs(of: \Self.$svc)
    private mutating func svcSaid(_ output: Svc.Output) {
        switch output {
        case .pong: ponged = true
        }
    }
    @Reachable var done: Bool { heard && ponged }
    @Eventually var settles: Bool { heard && ponged }
}

@TLAModel
struct WO_L1_POS {
    @Owned private(set) var p = P_WO_L1_POS()
    private(set) var heard = false
    private(set) var sent = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        try p.ring()
        sent = true
    }
    @Outputs(of: \Self.p)
    private mutating func parentSaid(_ output: P_WO_L1_POS.Output) {
        switch output {
        case .heard: heard = true
        }
    }
    @Reachable var done: Bool { heard }
    @Eventually var settles: Bool { heard }
}
