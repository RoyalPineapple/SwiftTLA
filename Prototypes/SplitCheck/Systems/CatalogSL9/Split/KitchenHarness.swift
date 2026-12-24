// Written by hand by DESIGN.md's rules from Kitchen in ReqReply.swift and the wall `@Linked var kitchen` in Counter.
// R5: held `@Linked` with the wall's capacity (1); R8: `order` takes no parameters. The environment's sends are
// unfair (round 0 assumes nothing of the counter).
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct KitchenHarness {
    @Linked(capacity: 1) var kitchen = Kitchen()
    /// Flips on every output the harness takes. A handler case that only breaks drops the output at the member, so
    /// it never waits in the outbox; flipping a bit keeps it, so the member's output steps wait for room as they do
    /// at the real holder (R6: the environment may drain outputs late).
    private(set) var tookOutput = false

    @Action mutating func sendOrder() throws {
        try $kitchen.send(.order)
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func kitchenSaid(_ call: Kitchen.Call) {
        switch call {
        case .taken: tookOutput = !tookOutput
        case .sorry: tookOutput = !tookOutput
        }
    }
}
