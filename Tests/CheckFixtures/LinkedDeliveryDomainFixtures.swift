import SwiftTLA
import SwiftTLAMacros

@TLAModel struct DomainRestrictedService {
    private(set) var consumed = 0

    @Action mutating func consume(@In(2...4) amount: Int) -> Int {
        consumed += amount
        return amount * 2
    }
}

@TLAModel struct DomainRestrictedCaller {
    @Linked var endpoint = DomainRestrictedService()
    private(set) var recorded = 0
    private(set) var answered = false

    @Process private mutating func read() async throws {
        recorded = try await endpoint.consume(amount: 5)
        answered = true
    }
}
