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
