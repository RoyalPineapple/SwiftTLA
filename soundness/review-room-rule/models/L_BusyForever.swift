import SwiftTLA
import SwiftTLAMacros

/// The member's owned spinner can always step, so the member never takes its inbox: a ring sent to it waits forever.
@TLAModel
struct L_BusyForever {
    @Linked var m = M_Busy()
    private(set) var heard = false
    @Action mutating func poke() throws { try $m.send(.ring) }
    @Outputs(of: \Self.$m)
    private mutating func memberSaid(_ output: M_Busy.Output) {
        switch output {
        case .done: heard = true
        }
    }
}
