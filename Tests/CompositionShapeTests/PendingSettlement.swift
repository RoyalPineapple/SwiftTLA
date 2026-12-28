import SwiftTLA
import SwiftTLAMacros

/// One unit is already promised. Without room the owned turn refuses before
/// writing. The unguarded stock promise is the R7 negative control.
@TLAModel
struct PendingSettlement {
    @Owned private(set) var search = DelayedSearch()
    private(set) var stock = 1
    private(set) var grants = 1
    private(set) var observed = 0

    @Action mutating func makeRoom() { search.find() }

    @Outputs(of: \Self.search)
    private mutating func settle(_ output: DelayedSearch.Output) {
        switch output {
        case .found: stock = 0
        }
    }

    @Action mutating func take() throws(Refusal) {
        try #when(stock > 0 && grants == 1)
        grants += 1
    }

    @Action mutating func record(@In(2...4) item: Int) throws(Refusal) {
        try #when(item != 3, "receiver refused")
        observed = item
    }
}

/// One return is addressed to the root process while another physical site
/// can hold requests. Use the generated caller's address and saved site.
@TLAModel
struct WaitingWithRoom {
    @Owned private(set) var search = DelayedSearch()
    @Linked var svc = Svc()
    private(set) var settled = false
    private(set) var returned = false

    @Action mutating func makeRoom() { search.find() }

    @Process private static func run() async throws {
        let answer = try await svc.ask()
        try await finish(answer)
    }

    @Step private mutating func finish(_ answer: Bool) { returned = answer }

    @Outputs(of: \Self.search)
    private mutating func clear(_ output: DelayedSearch.Output) {
        switch output {
        case .found: settled = true
        }
    }

    @Outputs(of: \Self.$svc)
    private mutating func receive(_ output: Svc.Output) {
        switch output {
        case .pong: break
        }
    }
}
