import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct T_O1_NLN {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Owned private(set) var m = M_NLN()
    private(set) var sent = false
    private(set) var heard = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        try m.ring()
        sent = true
    }
    @Outputs(of: \Self.m)
    private mutating func memberSaid(_ output: M_NLN.Output) {
        switch output {
        case .done:
            heard = true
            outputs.heard()
        }
    }
    @Reachable var done: Bool { heard }
    @Eventually var settles: Bool { heard }
}
