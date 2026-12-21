import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct RangeMapping {
    let start: Int
    let end: Int
    private(set) var closed: [Int]
    private(set) var halfOpen: [Int]
    private(set) var image: Set<Int>
    private(set) var refreshed = false

    init(start: Int, end: Int) {
        self.start = start
        self.end = end
        closed = (start...end).map { item in item }
        halfOpen = (start..<end).map { $0 }
        image = Set((start...end).map { $0 % 2 })
    }

    var numbers: ClosedRange<Int> { start...end }

    @TLAName("MappedImage") @Invariant var mappedImage: Bool {
        refreshed || Set(numbers.map { member in member % 2 }) == image
    }

    @TLAName("Refresh") @Action mutating func refresh() throws {
        try #when(!refreshed)
        image = Set(image.map { member in member + 1 })
        refreshed = true
    }
}

@TLAModel
struct CollectionImages {
    let count: Int
    private(set) var items: [Int]
    private(set) var sums: Set<Int>

    init(count: Int) {
        self.count = count
        items = Array(repeating: 3, count: count)
        sums = Set((0..<count).flatMap { x in
            (0..<count).map { y in x + y }
        })
    }

    @TLAName("Extend") @Action mutating func extend() {
        items = [1] + items + [2]
        sums = Set(sums.flatMap { value in [value, value + 1] })
    }
}

@TLAModel
struct FilteredOffsets {
    private(set) var chosen = 0

    @Action mutating func select() {
        let offsets = (3..<9).filter { index in index % 2 == 0 }
        chosen = offsets[0] * 10 + offsets[2]
    }
}

@TLAModel
struct FilteredSetImages {
    private(set) var image: Set<Int> = []

    static func singletonImage(_ value: Int) -> Set<Int> {
        Set([0, value, value + 1])
    }

    static func filteredImage() -> Set<Int> {
        let candidates = (3..<9).filter { $0 % 2 == 0 }
        return Set(candidates.flatMap { value in singletonImage(value) })
    }

    @Action mutating func collect() {
        image = Self.filteredImage()
    }
}


@TLAModel
struct GenericPermutationImage {
    let members: Set<Int>
    private(set) var orderings: Set<[Int]> = []

    private static func permutations<Element: Hashable>(_ members: Set<Element>) -> Set<[Element]> {
        func permutationsOf(_ remaining: Set<Element>) -> Set<[Element]> {
            guard !remaining.isEmpty else { return Set([[]]) }
            return Set(remaining.flatMap { last in
                permutationsOf(remaining.subtracting([last])).map { ordering in ordering + [last] }
            })
        }
        return permutationsOf(members)
    }

    @Action mutating func collect() {
        orderings = Self.permutations(members)
    }
}
