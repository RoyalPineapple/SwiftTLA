import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ProjectionCounter {
    private(set) var trace = 0

    @Action mutating func record(@In(1...4) digit: Int) { trace = 10 * trace + digit }
}

@TLAModel
struct ProjectionSearch {
    @Owned private(set) var counter = ProjectionCounter()

    @Process private static func run() async throws {
        try await retry()
        try await resume()
        try await self_named()
        try await deliver_self__send_counter()
    }

    @Step private mutating func retry() { counter.record(digit: 1) }
    @Step private mutating func resume() { counter.record(digit: 2) }
    @Step private mutating func self_named() { counter.record(digit: 3) }
    @Step private mutating func deliver_self__send_counter() { counter.record(digit: 4) }

    // Only the first continuation violates the claim. Query it on each projected state.
    @TLAName("SearchValid") @Invariant var valid: Bool { counter.trace != 1 }
}

@TLAModel
struct ProjectionJudge {
    @Owned private(set) var loops = ProjectionSearch()
}

@TLAModel
struct ProjectionOffice {
    @Owned private(set) var judge = ProjectionJudge()
}

@TLAModel
struct ProjectionServer {
    private(set) var received = 0

    @Action mutating func retry(@In(1...2) marker: Int) -> Int {
        received = 10 * received + marker
        return marker
    }
}

@TLAModel
struct ProjectionCaller {
    @Linked var server: ProjectionServer
    private(set) var first = 0
    private(set) var second = 0

    @Process private mutating func run() async throws {
        let left = try await server.retry(marker: 1)
        first = left
        let right = try await server.retry(marker: 2)
        second = right
    }
}

@TLAModel
struct ProjectionRoom {
    @Linked var server = ProjectionServer()
    @Owned private(set) var loops = ProjectionCaller(server: \Self.$server)
}
