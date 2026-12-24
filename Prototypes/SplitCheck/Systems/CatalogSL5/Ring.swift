import SwiftTLA
import SwiftTLAMacros

// Catalog SL5 (soundness/attack-liveness/specs/Ring.tla): a ring of three, 0 -> 1 -> 2 -> 0. Each member sends "go"
// only after it got "go" from the one before it, so nobody sends: the system stops at the start.
// SwiftTLA has no ring of inboxes: links form a tree (a holder sends to its member; the member answers through its
// outputs). So 2's "go" to 0 travels as 2's output to 1, which passes it on as its own output to 0. The waits form
// the same ring.

@TLAModel
struct NodeTwo {
    @Outputs
    enum Output: Hashable, Sendable {
        case go
    }

    private(set) var got = false
    private(set) var sent = false

    @Action mutating func go() {
        got = true
    }

    @Process private static func run() async throws {
        try await send()
    }

    @Step private mutating func send() throws {
        try #when(got && !sent)
        sent = true
        outputs.go()
    }

    @Eventually var eventuallySent: Bool { sent }
}

@TLAModel
struct NodeOne {
    @Outputs
    enum Output: Hashable, Sendable {
        case goFromTwo
    }

    @Linked var two = NodeTwo()
    private(set) var got = false
    private(set) var sent = false

    /// Receives and passes on in one step: SwiftTLA refuses a `send` from a process step of a model with members.
    @Action mutating func go() throws {
        got = true
        sent = true
        try $two.send(.go)
    }

    @Outputs(of: \Self.$two)
    private mutating func twoSaid(_ output: NodeTwo.Output) {
        switch output {
        case .go: outputs.goFromTwo()
        }
    }

    @Eventually var eventuallySent: Bool { sent }
}

@TLAModel
struct NodeZero {
    @Linked var one = NodeOne()
    private(set) var got = false
    private(set) var sent = false

    /// A process step in the TLA+; SwiftTLA sends from an action of a model with members.
    @Fair @Action mutating func send() throws {
        try #when(got && !sent)
        sent = true
        try $one.send(.go)
    }

    @Outputs(of: \Self.$one)
    private mutating func oneSaid(_ output: NodeOne.Output) {
        switch output {
        case .goFromTwo: got = true
        }
    }

    /// Ev0.
    @Eventually var eventuallySent: Bool { sent }
}
