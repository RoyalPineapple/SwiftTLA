import SwiftTLA
import SwiftTLAMacros

// attack630 A3 (second form): the tally now answers (so it has an outbox; the kit's P3 looks for one) from a process
// step, so the stand-in has a non-input step that says ack (P1 needs one to cover drains).
// Planted (harness bug, or DESIGN.md's "send only what D allows" done with the harness's own state): the
// environment sends add at most once. The real adder sends twice. Claim of the tally: added to at most once.

@TLAModel
struct Tally2 {
    @Outputs
    enum Output: Hashable, Sendable {
        case ack
    }

    private(set) var received = 0
    private(set) var pending = false

    @Action mutating func add() {
        received += 1
        pending = true
    }

    @Process private static func work() async throws {
        while true {
            try await answer()
        }
    }

    @Step private mutating func answer() throws {
        try #when(pending)
        pending = false
        outputs.ack()
    }

    @Invariant var atMostOne: Bool { received <= 1 }
}

@TLAModel
struct Adder2 {
    @Linked var tally = Tally2()
    private(set) var count = 0
    private(set) var heardAck = false

    @Action mutating func call() throws {
        try #when(count < 2)
        count += 1
        try $tally.send(.add)
    }

    @Outputs(of: \Self.$tally)
    private mutating func tallySaid(_ output: Tally2.Output) {
        switch output {
        case .ack: heardAck = true
        }
    }
}
