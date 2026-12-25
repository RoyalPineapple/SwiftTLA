import SwiftTLA
import SwiftTLAMacros

/// A counter that serves one customer and finishes. Its last step makes an output.
@TLAModel
struct LastSaleCounter {
    @Outputs enum LastSaleOut: Hashable, Sendable { case sold(ticket: Int) }
    private(set) var nextTicket = 0
    private(set) var nowServing = 0

    @Action mutating func pay() throws {
        try #when(nextTicket < 1, "The one ticket is already sold")
        nextTicket += 1
    }

    @Process private mutating func counter() async throws {
        while try await serve() {}
    }

    @Step private mutating func serve() throws -> Bool {
        try #when(nextTicket > nowServing)
        outputs.sold(ticket: nowServing)
        nowServing += 1
        return nowServing < 1
    }
}
