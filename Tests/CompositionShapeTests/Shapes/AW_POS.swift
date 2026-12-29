import SwiftTLA
import SwiftTLAMacros

@Fair @TLAModel
struct AW_POS {
    @Linked var svc = Svc()
    @Linked var m = M_POS_Q(svc: \Self.$svc)
    private(set) var got = false
    private(set) var finished = false
    private(set) var ponged = false
    private(set) var rang = false
    @Process private mutating func go() async throws {
        got = try await m.ask()
        rang = try await m.ring()
    }
    @Outputs(of: \Self.$m)
    private mutating func memberSaid(_ output: M_POS_Q.Output) {
        switch output {
        case .done: finished = true
        }
    }
    @Outputs(of: \Self.$svc)
    private mutating func svcSaid(_ output: Svc.Output) {
        switch output {
        case .pong: ponged = true
        }
    }
    @Reachable var done: Bool { got && rang && finished && ponged }
    @Eventually var settles: Bool { got && rang && finished && ponged }
}
