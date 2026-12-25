import SwiftTLA
import SwiftTLAMacros

/// L_PingT plus a process that awaits an answer from the member.
@TLAModel
struct L_Await {
    @Linked var m = M_Ask()
    private(set) var t = false
    private(set) var got = false
    @Action mutating func tick() { t = !t }
    @Action mutating func poke() throws { try $m.send(.ring) }
    @Process private mutating func run() async throws {
        got = try await m.ask()
    }
    @Outputs(of: \Self.$m)
    private mutating func memberSaid(_ output: M_Ask.Output) throws {
        switch output {
        case .done: try $m.send(.ring)
        }
    }
}
