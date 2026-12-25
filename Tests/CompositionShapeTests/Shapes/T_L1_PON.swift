import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct T_L1_PON {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var m = M_PON()
    private(set) var sent = false
    private(set) var heard = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        try $m.send(.ring)
        sent = true
    }
    @Outputs(of: \Self.$m)
    private mutating func memberSaid(_ output: M_PON.Output) {
        switch output {
        case .done:
            heard = true
            outputs.heard()
        }
    }
    @Reachable var done: Bool { heard }
    @Eventually var settles: Bool { heard }
}
