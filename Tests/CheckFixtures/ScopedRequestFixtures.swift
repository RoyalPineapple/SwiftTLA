import SwiftTLA
import SwiftTLAMacros

/// The client's request argument is read after an `if` that writes it. Carried into the owner, the rest of the turn
/// runs in both arms of the `if`, so the request leaves from each arm.
@TLAModel
struct ScopedRequestOwner {
    @Linked var service = ScopedRequestService()
    @Owned private(set) var client = ScopedRequestClient(service: \Self.$service)

    @Invariant var answeredWithTheLoweredCount: Bool { client.answer == -1 || client.answer == 0 }
    @Reachable var answered: Bool { client.answer == 0 }
}

@TLAModel
struct ScopedRequestService {
    private(set) var served = 0

    @Action mutating func get(@In(0...1) count: Int) -> Int {
        served += 1
        return count
    }
}

@TLAModel
struct ScopedRequestClient {
    @Linked var service: ScopedRequestService
    private(set) var count = 1
    private(set) var answer = -1

    @Process private mutating func ask() async throws {
        if count > 0 { count -= 1 }
        let reply = try await service.get(count: count)
        answer = reply
    }
}
