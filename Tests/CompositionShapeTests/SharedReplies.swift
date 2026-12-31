import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct OnceService {
    private(set) var claimed = false

    @Action mutating func take() -> Bool {
        let first = !claimed
        claimed = true
        return first
    }
}

@Fair @TLAModel
struct ReplyClient {
    @Linked var service: OnceService
    private(set) var accepted = false
    private(set) var answered = false

    @Process private mutating func run() async throws {
        accepted = try await service.take()
        answered = true
    }
}

@TLAModel
struct TwoRequesters1 {
    @Linked(capacity: 1) var service = OnceService()
    @Linked var left = ReplyClient(service: \Self.$service)
    @Linked var right = ReplyClient(service: \Self.$service)
}

@TLAModel
struct TwoRequesters2 {
    @Linked(capacity: 2) var service = OnceService()
    @Linked var left = ReplyClient(service: \Self.$service)
    @Linked var right = ReplyClient(service: \Self.$service)
}

@TLAModel
struct TwoRequesters3 {
    @Linked(capacity: 3) var service = OnceService()
    @Linked var left = ReplyClient(service: \Self.$service)
    @Linked var right = ReplyClient(service: \Self.$service)
}
