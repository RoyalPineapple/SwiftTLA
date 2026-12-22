import SwiftTLA
import SwiftTLAMacros

/// Keeps the squares of the even members; `emptyMembership` divides by the length of an empty array.
@TLAModel
struct TypedCollectionGeneratedModel {
    private(set) var values: Set<Int> = [1, 2, 3, 4]
    private(set) var empty: [Int] = []

    @Action mutating func keepEvenSquares() {
        values = Set(values.filter { value in value % 2 == 0 }.map { value in value * value })
    }

    @Action mutating func emptyMembership() throws {
        try #when(empty.contains(1 / empty.count))
    }
}

/// Bounded quantifiers over ranges and collections. `firstError` reaches `1 % 0` after a member that passes.
@TLAModel
struct TypedQuantifierGeneratedModel {
    private(set) var result = false
    private(set) var members: Set<Int> = []
    private(set) var divisors: [Int] = [1, 0, -1, 1]

    @Action mutating func findEven() { result = (1...4).contains { value in value % 2 == 0 } }

    @Action mutating func allPositive() { result = (1...4).allSatisfy { value in value > 0 } }

    @Action mutating func emptyAll() { result = (2..<2).allSatisfy { value in value < 0 } }

    @Action mutating func emptyAny() { result = (2..<2).contains { value in value >= 0 } }

    @Action mutating func updateMembers() {
        members = members.union(Set([1])).union(Set([1, 2, 3, 4, 5]).filter { value in value <= 3 }).subtracting(Set([2, 4]))
        result = members.count == 2 && members.contains(1) && members.contains(3)
            && divisors.filter { divisor in divisor == 1 }.count == 2
    }

    @Action mutating func falseBeforeError() { result = divisors.allSatisfy { divisor in 1 % divisor != 0 } }

    @Action mutating func firstError() { result = divisors.allSatisfy { divisor in 1 % divisor == 0 } }
}

/// Updates a dictionary with enum keys and values in place, and reads it back.
@TLAModel
struct ContextualCollectionModel {
    enum Key: String, CaseIterable {
        case first = "key-first", second = "key-second"
    }
    enum Entry: String, CaseIterable {
        case first = "entry-first", second = "entry-second"
    }

    private(set) var table: [Key: Entry] = [.first: .first, .second: .first]
    private(set) var selected: Entry = .first

    @Action mutating func update() throws {
        try #when(selected == .first)
        if table[.first] == .first {
            table[.first] = .second
        }
    }

    @Action mutating func read() { selected = table[.first]! }
}

/// Folds a sequence from the right. `maskedFailure` ignores the accumulator and divides by an element that is zero.
@TLAModel
struct FoldGeneratedModel {
    private(set) var values: [Int] = [1, 2, 2, 3]
    private(set) var total = 0

    @Action mutating func fold() {
        total = values.foldRight(4) { element, accumulated in element - accumulated }
    }

    @Action mutating func maskedFailure() {
        total = [1, 0].foldRight(4) { element, _ in 1 / element }
    }
}
