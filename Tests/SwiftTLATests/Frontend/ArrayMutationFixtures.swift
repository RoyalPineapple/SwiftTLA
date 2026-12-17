import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ScheduledItems {
    var items: [Int] = [4, 5, 6]
    var batch: [Int] = [7, 7]

    @Action("Remove") mutating func remove(@In(0...2) index: Int) throws {
        try require(index < items.count)
        items.remove(at: index)
    }

    @Action("Append") mutating func append() throws {
        try require(items.count <= 3)
        items.append(contentsOf: batch)
    }
}

@TLAModel
struct SwappableItems {
    var items: [Int] = [5, 3, 8]

    @Action("Swap") mutating func swap(@In(0...3) last: Int) {
        items.swapAt(0, last)
    }
}
