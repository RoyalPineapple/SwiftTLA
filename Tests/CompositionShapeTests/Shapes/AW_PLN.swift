import SwiftTLA
import SwiftTLAMacros

@Fair @TLAModel
struct AW_PLN {
    @Linked var m = M_PLN_Q()
    private(set) var got = false
    private(set) var finished = false
    private(set) var rang = false
    @Process private mutating func go() async throws {
        got = try await m.ask()
        rang = try await m.ring()
    }
    @Outputs(of: \Self.$m)
    private mutating func memberSaid(_ output: M_PLN_Q.Output) {
        switch output {
        case .done: finished = true
        }
    }
    @Reachable var done: Bool { got && rang && finished }
    @Eventually var settles: Bool { got && rang && finished }
}
