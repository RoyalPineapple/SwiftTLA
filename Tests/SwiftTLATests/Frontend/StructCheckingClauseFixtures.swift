import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct BoundedClauseCounter {
    let lower: Int
    let upper: Int
    private(set) var value = 0

    @Assumption var validLower: Bool { lower >= 0 }
    @SwiftTLAMacros.Assumption var ordered: Bool { lower <= upper }

    @Constraint var inBounds: Bool { value <= upper }
    @SwiftTLAMacros.Constraint var beforeFour: Bool { value < 4 }

    @TLAName("Advance") @Action mutating func advance() { value += 1 }
}

@TLAModel
struct EvenCapacity {
    let capacity: Int

    @Assumption var positive: Bool { capacity > 0 }
    @Assumption var even: Bool { capacity % 2 == 0 }
}

@TLAModel
struct ConstantArithmetic {
    static let base = 2
    @Assumption var arithmetic: Bool { Self.base + 1 == 3 }
}

@TLAModel
struct IndependentSymmetryCounter {
    @TLADomain(Set<Set<Int>>([[1, 2]])) let clients: Set<Int>
    @TLADomain(Set<Set<String>>([["a", "b"]])) let keys: Set<String>
    private(set) var count = 0

    @TLAName("individual") @Symmetry var independent: (Set<Int>, Set<String>) { (clients, keys) }
    @TLAName("Inc") @Action mutating func inc() { count += 1 }
}
