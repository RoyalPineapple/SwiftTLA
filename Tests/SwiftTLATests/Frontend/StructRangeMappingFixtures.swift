import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct RangeMapping {
    let start: Int
    let end: Int
    var closed: [Int]
    var halfOpen: [Int]
    var image: Set<Int>
    var refreshed = false

    init(start: Int, end: Int) {
        self.start = start
        self.end = end
        closed = (start...end).map { item in item }
        halfOpen = (start..<end).map { $0 }
        image = Set((start...end).map { $0 % 2 })
    }

    var numbers: ClosedRange<Int> { start...end }

    @Invariant("MappedImage") var mappedImage: Bool {
        refreshed || Set(numbers.map { member in member % 2 }) == image
    }

    @Action("Refresh") mutating func refresh() throws {
        try require(!refreshed)
        image = Set(image.map { member in member + 1 })
        refreshed = true
    }
}

@TLAModel
struct CollectionImages {
    let count: Int
    var items: [Int]
    var sums: Set<Int>

    init(count: Int) {
        self.count = count
        items = Array(repeating: 3, count: count)
        sums = Set((0..<count).flatMap { x in
            (0..<count).map { y in x + y }
        })
    }

    @Action("Extend") mutating func extend() {
        items = [1] + items + [2]
        sums = Set(sums.flatMap { value in [value, value + 1] })
    }
}
