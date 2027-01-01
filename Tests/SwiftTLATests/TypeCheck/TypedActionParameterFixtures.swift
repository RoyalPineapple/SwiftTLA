import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct TypedParameterSelection {
    private(set) var result: Int = 0

    @Action mutating func choose(@In(Set<Int>([1, 2])) selection: Int) {
        result = selection + 1
    }
}

/// `copied` reads `value` after the step wrote it, so both hold the member.
@TLAModel
struct BoundOrderedAssignment {
    private(set) var value: Int = 0
    private(set) var copied: Int = 0

    @Action mutating func select(@In(Set<Int>([1, 2])) member: Int) {
        value = member
        copied = value
    }
}

/// One step replaces an entry of a total table, adds an entry to an empty dictionary and replaces the first
/// element of a zero-based sequence, all from the action's arguments.
@TLAModel
struct CollectionParameterUpdates {
    enum Key: String, CaseIterable, FiniteTLAValueDomain {
        case first, second
        static var defaultValue: Self { .first }
        static let finiteValues = allCases
    }

    private(set) var table: [Key: Int] = [.first: 0, .second: 0]
    private(set) var partial: [Key: Int] = [:]
    private(set) var sequence: ZeroBasedSequence<Int> = ZeroBasedSequence<Int>([0, 0])

    @Action mutating func replace(key: Key, @In(Set<Int>([1, 2])) value: Int) {
        table[key] = value
        partial[key] = value
        sequence = ZeroBasedSequence<Int>([value, sequence[1]!])
    }
}
