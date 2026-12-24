// Written by hand by DESIGN.md's rules from Responder in OneWay.swift and the wall `@Linked var responder` in Waiter.
// R5: held `@Linked` with the wall's capacity (1); R8: `done` takes no parameters.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ResponderHarness {
    @Linked(capacity: 1) var responder = Responder()
    /// Flips on every output the harness takes. A handler case that only breaks drops the output at the member, so
    /// it never waits in the outbox; flipping a bit keeps it, so the member's output steps wait for room as they do
    /// at the real holder (R6: the environment may drain outputs late).
    private(set) var tookOutput = false

    @Action mutating func sendDone() throws {
        try $responder.send(.done)
    }

    @Outputs(of: \Self.$responder)
    private mutating func responderSaid(_ output: Responder.Output) {
        switch output {
        case .go: tookOutput = !tookOutput
        }
    }
}
