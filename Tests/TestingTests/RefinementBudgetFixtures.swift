import SwiftTLA
import SwiftTLAMacros

/// A chain of 301 states that differ only where `inc` is refused, at the end.
/// Each refinement round splits off one state, so refinement takes about 300 rounds.
@TLAModel
struct ChainCounter {
    private(set) var x = 0

    @Action mutating func inc() throws -> Int {
        try #when(x < 300)
        x += 1
        return x
    }
}

@Fair @TLAModel
struct ChainClient {
    @Linked var counter: ChainCounter
    private(set) var count = 0
    private(set) var finished = false

    @Process private mutating func run() async throws {
        count = try await counter.inc()
        finished = true
    }
}

@TLAModel
struct ChainOwner {
    @Linked var counter = ChainCounter()
    @Owned private(set) var client = ChainClient(counter: \Self.$counter)
}

/// After its one request the client waits for a flag that nothing sets, so its process stops unfinished.
/// Three equivalent choices.
@TLAModel
struct OnceService {
    private(set) var choice = 0

    @Action mutating func ask() throws -> Bool {
        try #when(choice == 0)
        let selected = try #oneOf(1...3)
        choice = selected
        return true
    }
}

@Fair @TLAModel
struct StuckAskingClient {
    @Linked var service: OnceService
    private(set) var first = false
    private(set) var second = false
    private(set) var finished = false

    @Process private mutating func request() async throws {
        first = try await service.ask()
        try await finish()
    }

    @Step private mutating func finish() throws {
        try #when(second)
        finished = true
    }
}

@TLAModel
struct StuckAskingOwner {
    @Linked var service = OnceService()
    @Owned private(set) var client = StuckAskingClient(service: \Self.$service)
}

/// A chain that a client can advance or only read.
@TLAModel
struct ReadableChain {
    private(set) var x = 0

    @Action mutating func inc() throws -> Int {
        try #when(x < 300)
        x += 1
        return x
    }

    @Action mutating func peek() -> Int { return x }
}

@Fair @TLAModel
struct AdvancingClient {
    @Linked var chain: ReadableChain
    private(set) var count = 0

    @Process private mutating func run() async throws {
        count = try await chain.inc()
    }
}

@Fair @TLAModel
struct PeekingClient {
    @Linked var chain: ReadableChain
    private(set) var seen = 0

    @Process private mutating func run() async throws {
        seen = try await chain.peek()
    }
}

/// Two chains with the same start, one advanced and one only read: one discovery, two refinements.
@TLAModel
struct SharedChainOwner {
    @Linked var advanced = ReadableChain()
    @Linked var watched = ReadableChain()
    @Owned private(set) var advancer = AdvancingClient(chain: \Self.$advanced)
    @Owned private(set) var peeker = PeekingClient(chain: \Self.$watched)
}
