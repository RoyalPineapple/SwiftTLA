// Written by hand by DESIGN.md's rules from Store in Replay.swift and the wall `@Linked var store` in Shop.
// R5: held `@Linked` with the wall's capacity (1); R8: `job` takes no parameters, so the harness sends `.job`.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct StoreHarness {
    @Linked(capacity: 1) var store = Store()
    /// Flips on every output the harness takes. A handler case that only breaks drops the output at the member, so
    /// it never waits in the outbox; flipping a bit keeps it, so the member's output steps wait for room as they do
    /// at the real holder (R6: the environment may drain outputs late).
    private(set) var tookOutput = false

    @Action mutating func sendJob() throws {
        try $store.send(.job)
    }

    @Outputs(of: \Self.$store)
    private mutating func storeSaid(_ output: Store.Output) {
        switch output {
        case .ack: tookOutput = !tookOutput
        }
    }
}
