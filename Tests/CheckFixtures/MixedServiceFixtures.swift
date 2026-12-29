import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct MixedService {
    private(set) var available = false

    @Action mutating func refresh() { available = true }

    @Action mutating func reserve() -> Bool {
        let accepted = available
        available = false
        return accepted
    }

    @Reachable var refreshed: Bool { available }
}

@TLAModel
struct MixedServiceOwner {
    @Linked var service = MixedService()

    @Action mutating func refresh() throws {
        try $service.send(.refresh)
    }
}

/// The process stays at its wait after an answer. The queue makes this
/// exercise the live network with an actual gateway on the owner.
@TLAModel
struct QueuedPoll {
    protocol Gate: Sendable { func wait() async }
    @Service @Fair var gate: any Gate
    @Linked(capacity: 1) var receiver = MixedService()

    @Action mutating func refresh() throws {
        try $receiver.send(.refresh)
    }

    @Process private mutating func run() async throws {
        while true { await gate.wait() }
    }
}
