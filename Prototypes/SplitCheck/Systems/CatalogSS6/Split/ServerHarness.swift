// Written by hand by DESIGN.md's rules from Server in Promise.swift and the wall `@Linked var server` in
// RetryingClient. R5: held `@Linked` with the wall's capacity (1). The environment sends any number in `job`'s domain.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ServerHarness {
    @Linked(capacity: 1) var server = Server()
    /// Flips on every output the harness takes. A handler case that only breaks drops the output at the member, so
    /// it never waits in the outbox; flipping a bit keeps it, so the member's output steps wait for room as they do
    /// at the real holder (R6: the environment may drain outputs late).
    private(set) var tookOutput = false

    @Action mutating func sendJob(@In(0...1) n: Int) throws {
        try $server.send(.job(n: n))
    }

    @Outputs(of: \Self.$server)
    private mutating func serverSaid(_ output: Server.Output) {
        switch output {
        case .ok: tookOutput = !tookOutput
        case .again: tookOutput = !tookOutput
        }
    }
}
