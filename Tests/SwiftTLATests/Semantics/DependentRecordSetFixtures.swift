import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct DependentRecordSetModel {
    struct Pair: Hashable, Sendable {
        let first: Int
        let second: Int
    }

    @TLADomain(IntRange(0, through: 4)) package let maximum: Int

    private(set) var pair: Pair

    init(maximum: Int) {
        self.maximum = maximum
        pair = anyOf(Set(Set<Int>([0, 1, 2, 3, 4]).filter { first in first <= maximum }.flatMap { first in
            (0...first).map { second in
                DependentRecordSetModel.Pair(first: first, second: second)
            }
        }).filter { candidate in candidate.first + candidate.second <= maximum })
    }

    @Action("stay") mutating func stay() throws { try require(true) }
}
