import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct StandaloneReplySource {
    private(set) var phase = 0

    @Action mutating func ask() throws -> Int {
        let reply = try #oneOf(1...2)
        phase = 1 - phase
        return reply
    }

    @Invariant var bounded: Bool { phase == 0 || phase == 1 }
}

@TLAModel
struct StandaloneReplyClient {
    @Linked var source: StandaloneReplySource
    private(set) var answer = 0
    private(set) var finished = false

    @Process private mutating func request() async throws {
        answer = try await source.ask()
        finished = true
    }
}

@TLAModel
struct StandaloneReplyOwner {
    @Linked var source = StandaloneReplySource()
    @Owned private(set) var client = StandaloneReplyClient(source: \Self.$source)

    @Invariant var atomicResume: Bool { client.finished || client.answer == 0 }
    @Reachable var firstReply: Bool { client.finished && client.answer == 1 }
    @Reachable var secondReply: Bool { client.finished && client.answer == 2 }
}
