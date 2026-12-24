// Written by hand by DESIGN.md's rules from Peer in MutualWait.swift and the wall `@Linked var peer` in Starter.
// R5: held `@Linked` with the wall's capacity (1); R8: `go` takes no parameters. The environment's sends are unfair.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PeerHarness {
    @Linked(capacity: 1) var peer = Peer()
    /// Flips on every output the harness takes. A handler case that only breaks drops the output at the member, so
    /// it never waits in the outbox; flipping a bit keeps it, so the member's output steps wait for room as they do
    /// at the real holder (R6: the environment may drain outputs late).
    private(set) var tookOutput = false

    @Action mutating func sendGo() throws {
        try $peer.send(.go)
    }

    @Outputs(of: \Self.$peer)
    private mutating func peerSaid(_ output: Peer.Output) {
        switch output {
        case .go: tookOutput = !tookOutput
        }
    }
}
