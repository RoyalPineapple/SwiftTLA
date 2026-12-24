// Written by hand by DESIGN.md's rules from Ponger in PingPong.swift and the wall `@Linked(capacity: 2) var ponger`
// in Pinger. R5: held `@Linked(capacity: 2)`. R6: the pinger sends at most one message a step.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PongerHarness {
    @Linked(capacity: 2) var ponger = Ponger()
    /// Flips on every output the harness takes. A handler case that only breaks drops the output at the member, so
    /// it never waits in the outbox; flipping a bit keeps it, so the member's output steps wait for room as they do
    /// at the real holder (R6: the environment may drain outputs late).
    private(set) var tookOutput = false

    @Action mutating func sendPing() throws {
        try $ponger.send(.ping)
    }

    @Action mutating func sendBye() throws {
        try $ponger.send(.bye)
    }

    @Outputs(of: \Self.$ponger)
    private mutating func pongerSaid(_ output: Ponger.Output) {
        switch output {
        case .ping: tookOutput = !tookOutput
        case .bye: tookOutput = !tookOutput
        }
    }
}
