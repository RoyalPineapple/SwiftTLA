import SwiftTLA
import SwiftTLAMacros

// Catalog SL8 (soundness/attack-liveness/specs/OneWay.tla): the control with no cycle. The responder warms up by a
// fair step of its own (private `warm`), then sends "go"; the waiter waits for "go", then sends "done". EvA holds.

@TLAModel
struct Responder {
    @Outputs
    enum Output: Hashable, Sendable {
        case go
    }

    private(set) var warm = false
    private(set) var sent = false

    @Action mutating func done() {
    }

    @Process private static func run() async throws {
        try await warmUp()
        try await sendGo()
    }

    @Step private mutating func warmUp() throws {
        try #when(!warm)
        warm = true
    }

    @Step private mutating func sendGo() throws {
        try #when(warm && !sent)
        sent = true
        outputs.go()
    }
}

@TLAModel
struct Waiter {
    @Linked var responder = Responder()
    private(set) var heard = false
    private(set) var sent = false

    /// A process step in the TLA+; SwiftTLA sends from an action of a model with members.
    @Fair @Action mutating func sendDone() throws {
        try #when(heard && !sent)
        sent = true
        try $responder.send(.done)
    }

    @Outputs(of: \Self.$responder)
    private mutating func responderSaid(_ output: Responder.Output) {
        switch output {
        case .go: heard = true
        }
    }

    /// EvA.
    @Eventually var eventuallySent: Bool { sent }
}
