import SwiftTLA
import SwiftTLAMacros

/// Compares the keys of a dictionary with an `Int` range, from either side. The range is half-open, so it is empty
/// when `upper` is one below `lower`.
@TLAModel
struct IntegerRangeDomainEqualityModel {
    package let members: Set<Int>
    package let lower: Int
    package let upper: Int

    private(set) var values: [Int: Int]
    private(set) var result = false

    init(members: Set<Int>, lower: Int, upper: Int) {
        self.members = members
        self.lower = lower
        self.upper = upper
        values = Dictionary(uniqueKeysWithValues: members.map { member in (member, 0) })
    }

    @Action mutating func check() { result = Set(values.keys) == Set(lower..<upper + 1) }

    @Action mutating func reversed() { result = Set(lower..<upper + 1) == Set(values.keys) }
}
