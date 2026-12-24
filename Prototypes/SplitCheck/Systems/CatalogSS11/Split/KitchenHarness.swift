// Written by hand by DESIGN.md's rules from Kitchen in WaitForVan.swift and the wall `@Linked var kitchen` in Counter.
// R5: held `@Linked` with the wall's capacity (1); R8: `accept` takes no parameters.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct KitchenHarness {
    @Linked(capacity: 1) var kitchen = Kitchen()
    /// Flips on every output the harness takes. A handler case that only breaks drops the output at the member, so
    /// it never waits in the outbox; flipping a bit keeps it, so the member's output steps wait for room as they do
    /// at the real holder (R6: the environment may drain outputs late).
    private(set) var tookOutput = false

    @Action mutating func sendAccept() throws {
        try $kitchen.send(.accept)
    }

    @Outputs(of: \Self.$kitchen)
    private mutating func kitchenSaid(_ call: Kitchen.Call) {
        switch call {
        case .taken: tookOutput = !tookOutput
        case .sorry: tookOutput = !tookOutput
        }
    }
}
