import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ShrinkingDomain {
    @Owned private(set) var search = DelayedSearch()
    private(set) var available: Set<Int> = [1, 2]
    private(set) var selected = 0

    @Action mutating func begin() { search.find() }
    @Action mutating func choose(@In(1...2) item: Int) throws(Refusal) {
        try #when(available.contains(item), "no longer available")
        selected = item
    }

    @Outputs(of: \Self.search)
    private mutating func found(_ output: DelayedSearch.Output) {
        switch output {
        case .found: available.remove(2)
        }
    }
}
