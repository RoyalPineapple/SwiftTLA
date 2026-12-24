import SwiftTLA
import SwiftTLAMacros

// Catalog SL1 (soundness/attack-liveness/specs/MutualWait.tla): mutual waiting across one linked wall. Each side
// sends "go" only after it heard "go" from the other. `heard` is private (tested only in the send step's guard).
// Nobody ever sends: the system stops at the start, and `eventuallySent` (EvA) fails.

@TLAModel
struct Peer {
    @Outputs
    enum Output: Hashable, Sendable {
        case go
    }

    private(set) var heard = false
    private(set) var sent = false

    @Action mutating func go() {
        heard = true
    }

    @Process private static func run() async throws {
        try await sendGo()
    }

    @Step private mutating func sendGo() throws {
        try #when(heard && !sent)
        sent = true
        outputs.go()
    }

    /// EvB.
    @Eventually var eventuallySent: Bool { sent }
}

@TLAModel
struct Starter {
    @Linked var peer = Peer()
    private(set) var heard = false
    private(set) var sent = false

    /// A process step in the TLA+; SwiftTLA sends from an action of a model with members.
    @Fair @Action mutating func sendGo() throws {
        try #when(heard && !sent)
        sent = true
        try $peer.send(.go)
    }

    @Outputs(of: \Self.$peer)
    private mutating func peerSaid(_ output: Peer.Output) {
        switch output {
        case .go: heard = true
        }
    }

    /// EvA.
    @Eventually var eventuallySent: Bool { sent }
}
