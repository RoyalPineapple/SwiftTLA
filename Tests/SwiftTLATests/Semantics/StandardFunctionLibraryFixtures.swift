import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PointwiseFunctionModel {
    private(set) var left: [Int: Int] = [1: 10, 3: 30]
    private(set) var right: [Int: Int] = [1: 2, 3: 4, 8: 8]
    private(set) var result: [Int: Int] = [:]
    private(set) var image: Set<Int> = Set<Int>([])

    @Action("combine") mutating func combine() {
        result = FunctionOperators.pointwise(left, right) { left, right in left - right }
    }

    @Action("range") mutating func range() { image = FunctionOperators.range(result) }
    @Action("restrict") mutating func restrict() { result = FunctionOperators.restrict(left, Set([3])) }
}

/// `lastItem` is not named `last`: Swift does not allow a property and the `last` action method to share a name.
@TLAModel
struct StandardUtilityModel {
    private(set) var items: [Int] = [1, 2, 2]
    private(set) var image: Set<Int> = []
    private(set) var lastItem: Int = 0
    private(set) var empty: Bool = false
    private(set) var overlaps: Bool = false

    @Action("inspect") mutating func inspect() {
        image = CollectionOperators.sequenceToSet(items)
        empty = CollectionOperators.isEmpty(items)
        overlaps = CollectionOperators.intersects(image, Set([2]))
    }

    @Action("clear") mutating func clear() { items = [] }

    @Action("last") mutating func last() { lastItem = CollectionOperators.last(items) }
}

@TLAModel
struct LinkedLexicographicOrderModel {
    private(set) var left: ZeroBasedSequence<Int> = [0: 1, 1: 2]
    private(set) var right: ZeroBasedSequence<Int> = [0: 1, 1: 3, 2: 0]
    private(set) var ordered: Bool = false

    @Action("compare") mutating func compare() {
        ordered = ZeroBasedSequenceOperators.lexicographicallyPrecedesOrEquals(left, right)
    }

    @Action("exchange") mutating func exchange() {
        left = [0: 1, 1: 3, 2: 0]
        right = [0: 1, 1: 2]
    }

    @Action("properPrefix") mutating func properPrefix() {
        left = [0: 1]
        right = [0: 1, 1: 2]
    }

    @Action("empty") mutating func empty() { left = [:] }

    @Action("equal") mutating func equal() {
        left = [0: 1, 1: 2]
        right = [0: 1, 1: 2]
    }
}
