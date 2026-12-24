import SwiftTLA
import SwiftTLAMacros

// Catalog SL3 (soundness/attack-liveness/specs/PingPong.tla, Cap=2, weak fairness): "every input leads to idle" when
// two members ping-pong. Each answers a ping with a ping unless it has stopped; each may stop only after it heard
// "bye" from the other, and stopping sends "bye". Nobody hears bye first, so the pings never end.
// The TLA+ starts with the ping in A's outbox; here the pinger's process sends it first.

@TLAModel
struct Ponger {
    @Outputs
    enum Output: Hashable, Sendable {
        case ping
        case bye
    }

    private(set) var stopped = false
    private(set) var heardBye = false

    @Action mutating func ping() {
        if !stopped {
            outputs.ping()
        }
    }

    @Action mutating func bye() {
        heardBye = true
    }

    @Process private static func run() async throws {
        try await stop()
    }

    @Step private mutating func stop() throws {
        try #when(heardBye && !stopped)
        stopped = true
        outputs.bye()
    }
}

@TLAModel
struct Pinger {
    @Linked(capacity: 2) var ponger = Ponger()
    private(set) var started = false
    private(set) var stopped = false
    private(set) var heardBye = false

    // Process steps in the TLA+; SwiftTLA sends from an action of a model with members.
    @Fair @Action mutating func start() throws {
        try #when(!started)
        started = true
        try $ponger.send(.ping)
    }

    @Fair @Action mutating func stop() throws {
        try #when(heardBye && !stopped)
        stopped = true
        try $ponger.send(.bye)
    }

    @Outputs(of: \Self.$ponger)
    private mutating func pongerSaid(_ output: Ponger.Output) throws {
        switch output {
        case .ping:
            if !stopped {
                try $ponger.send(.ping)
            }
        case .bye:
            heardBye = true
        }
    }

    /// InputLeadsToIdle: after the first ping, nothing is left in flight.
    @Eventually var inputLeadsToIdle: Bool { started && pendingDeliveries.isEmpty }
}
