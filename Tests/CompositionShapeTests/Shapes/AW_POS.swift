import SwiftTLA
import SwiftTLAMacros

@Fair @TLAModel
struct AW_POS {
    @Linked var svc = Svc()
    @Linked var m = M_POS_Q(svc: \Self.$svc)
    private(set) var got = false
    @Process private mutating func go() async throws {
        got = try await m.ask()
    }
    @Outputs(of: \Self.$m)
    private mutating func memberSaid(_ output: M_POS_Q.Output) {
        switch output {
        case .done: break
        }
    }
    @Outputs(of: \Self.$svc)
    private mutating func svcSaid(_ output: Svc.Output) {
        switch output {
        case .pong: break
        }
    }
    @Reachable var done: Bool { got }
    @Eventually var settles: Bool { got }
}
