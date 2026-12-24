// Written by hand by DESIGN.md's rules from Worker in Stop.swift and the wall `@Linked var worker` in Client.
// R5: the real worker is held `@Linked` with the wall's capacity (1), not `@Owned`. With a linked member the
// library's inbox is the door: `send` waits for room, every delivery is weakly fair, and a refusal is
// NoUnacceptedMessage (which goes to the full check). So the `door`/`deliver`/`setAsideRefused`/`afterRefusal`
// machinery of the pre-attack harness is not needed: the harness is only the any-sender environment.
// R6: the client sends one message a step. The output handler takes every case the client takes (see tookOutput).
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct WorkerHarness {
    @Linked(capacity: 1) var worker = Worker()
    /// Flips on every output the harness takes. A handler case that only breaks drops the output at the member, so
    /// it never waits in the outbox; flipping a bit keeps it, so the member's output steps wait for room as they do
    /// at the real holder (R6: the environment may drain outputs late).
    private(set) var tookOutput = false

    @Action mutating func sendJob(@In(1...2) n: Int) throws {
        try $worker.send(.job(n: n))
    }

    @Outputs(of: \Self.$worker)
    private mutating func workerSaid(_ output: Worker.Output) {
        switch output {
        case .done: tookOutput = !tookOutput
        }
    }
}
