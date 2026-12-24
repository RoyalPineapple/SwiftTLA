// Written by hand by DESIGN.md's rules from Receiver in Starve.swift and the wall `@Linked(capacity: 1) var receiver`
// in Hub. R5: held `@Linked(capacity: 1)`. The receiver keeps nothing private, so its stand-in is the receiver
// itself and the hub's side is the hub (not written again). A2: the wall has two senders, so DESIGN.md sends it to
// the full check; the harness is written to show what the member's side says.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ReceiverHarness {
    @Linked(capacity: 1) var receiver = Receiver()
    /// Flips on every output the harness takes. A handler case that only breaks drops the output at the member, so
    /// it never waits in the outbox; flipping a bit keeps it, so the member's output steps wait for room as they do
    /// at the real holder (R6: the environment may drain outputs late).
    private(set) var tookOutput = false

    @Action mutating func sendRequest(@In(1...2) from: Int) throws {
        try $receiver.send(.request(from: from))
    }

    @Outputs(of: \Self.$receiver)
    private mutating func receiverSaid(_ output: Receiver.Output) {
        switch output {
        case .ack: tookOutput = !tookOutput
        }
    }
}
