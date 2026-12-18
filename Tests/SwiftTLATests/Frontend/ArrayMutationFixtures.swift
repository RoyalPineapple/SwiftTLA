import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ScheduledItems {
    private(set) var items: [Int] = [4, 5, 6]
    private(set) var batch: [Int] = [7, 7]

    @TLAName("Remove") @Action mutating func remove(@In(0...2) index: Int) throws {
        try require(index < items.count)
        items.remove(at: index)
    }

    @TLAName("Append") @Action mutating func append() throws {
        try require(items.count <= 3)
        items.append(contentsOf: batch)
    }
}

@TLAModel
struct SwappableItems {
    private(set) var items: [Int] = [5, 3, 8]

    @TLAName("Swap") @Action mutating func swap(@In(0...3) last: Int) {
        items.swapAt(0, last)
    }
}
