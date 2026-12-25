import SwiftTLA
import SwiftTLAMacros

@Fair @TLAModel
struct AW_PLN {
    @Linked var m = M_PLN_Q()
    private(set) var got = false
    @Process private mutating func go() async throws {
        got = try await m.ask()
    }
    @Outputs(of: \Self.$m)
    private mutating func memberSaid(_ output: M_PLN_Q.Output) {
        switch output {
        case .done: break
        }
    }
    @Reachable var done: Bool { got }
    @Eventually var settles: Bool { got }
}
