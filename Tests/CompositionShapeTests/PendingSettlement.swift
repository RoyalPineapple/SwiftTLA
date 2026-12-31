import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct DelayedSearch {
    @Outputs enum Output: Hashable, Sendable { case found }
    private(set) var pending = false
    @Action mutating func find() { pending = true }
    @Process private static func run() async throws {
        while true { try await finish() }
    }
    @Step private mutating func finish() throws {
        try #when(pending)
        pending = false
        outputs.found()
    }
}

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

/// The sender's domain deliberately contains an item the receiver never
/// accepts from outside. Both endpoints still refuse their own invalid inputs.
@TLAModel
struct SettlementDesk {
    @Linked(capacity: 1) var receiver = PendingSettlement()
    private(set) var posted = 0

    @Action mutating func reserve() throws {
        try $receiver.send(.take)
        posted = 1
    }

    @Action mutating func begin() throws {
        try $receiver.send(.makeRoom)
        posted = 0
    }

    @Action mutating func submit(@In(2...5) item: Int) throws {
        try $receiver.send(.record(item: item))
        posted = item
    }
}
