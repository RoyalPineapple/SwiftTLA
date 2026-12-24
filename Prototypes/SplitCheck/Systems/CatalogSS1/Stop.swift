import SwiftTLA
import SwiftTLAMacros

// Catalog SS1 (soundness/attack-safety/models/a1/Stop.tla): private state that steers enabledness.
// The client sends job 1, waits for done 1, sends job 2 (and waits for done 2). The worker stores the job and answers it
// in a process step guarded by `slots > 0`; `slots` (1) is private and never leaves, so the stand-in drops it.
// The real worker answers once, then the system stops with the client waiting.

@TLAModel
struct Worker {
    @Outputs
    enum Output: Hashable, Sendable {
        case done(n: Int)
    }

    private(set) var pending = 0
    private(set) var slots = 1

    @Action mutating func job(@In(1...2) n: Int) {
        pending = n
    }

    @Process private static func work() async throws {
        try await first()
        try await second()
    }

    @Step private mutating func first() throws {
        try #when(pending != 0 && slots > 0)
        slots -= 1
        outputs.done(n: pending)
        pending = 0
    }

    @Step private mutating func second() throws {
        try #when(pending != 0 && slots > 0)
        slots -= 1
        outputs.done(n: pending)
        pending = 0
    }
}

@TLAModel
struct Client {
    @Linked var worker = Worker()
    private(set) var sent = 0
    private(set) var got = 0

    // The TLA+ client is a process; SwiftTLA refuses a `send` from a process step of a model with members ("A process
    // of a model with members cannot reach them yet"), so each turn is a fair action.
    @Fair @Action mutating func sendFirst() throws {
        try #when(sent == 0)
        sent = 1
        try $worker.send(.job(n: 1))
    }

    @Fair @Action mutating func sendSecond() throws {
        try #when(sent == 1 && got == 1)
        sent = 2
        try $worker.send(.job(n: 2))
    }

    @Outputs(of: \Self.$worker)
    private mutating func workerSaid(_ output: Worker.Output) {
        switch output {
        case .done(let n): got = n
        }
    }
}
