import SwiftTLA
import SwiftTLAMacros

/// A ledger whose guard, steps and invariants call recursive helper functions.
///
/// `total` recurses with the addition after the call; `totalFrom` recurses as its last act (a tail call), with an
/// accumulator; `length` drops the last entry; `isEven` and `isOdd` call each other. Each body indexes a Swift
/// array from 0. The entries only grow, so a settled balance never exceeds their total.
@TLAModel
struct RecursiveHelperLedger {
    private(set) var entries: [Int] = [2, 1]
    private(set) var balance: Int = 0

    /// The sum of the entries, the first entry first.
    static func total(_ values: [Int]) -> Int {
        values.isEmpty ? 0 : values[0] + total(Array(values.dropFirst()))
    }

    /// `subtotal` plus the sum of the entries. The recursive call is the last thing the helper does.
    static func totalFrom(_ values: [Int], _ subtotal: Int) -> Int {
        values.isEmpty ? subtotal : totalFrom(Array(values.dropFirst()), subtotal + values[0])
    }

    /// The number of entries, counted from the last.
    static func length(_ values: [Int]) -> Int {
        values.isEmpty ? 0 : 1 + length(Array(values.dropLast()))
    }

    static func isEven(_ number: Int) -> Bool {
        number == 0 ? true : isOdd(number - 1)
    }

    static func isOdd(_ number: Int) -> Bool {
        number == 0 ? false : isEven(number - 1)
    }

    @Action("post") mutating func post() throws {
        try require(Self.total(entries) < 6)
        entries.append(1)
    }

    @Action("settle") mutating func settle() {
        balance = Self.totalFrom(entries, 0)
    }

    @Invariant("BalanceNeverExceedsTheEntries") var balanceNeverExceedsTheEntries: Bool {
        balance <= Self.total(entries) && Self.length(entries) >= 2
    }

    @Invariant("ParityIsDecided") var parityIsDecided: Bool {
        Self.isEven(balance) != Self.isOdd(balance)
    }
}

/// ZSequences' `IsLexLeq`, written as a recursive helper over Swift arrays: the first index where the arrays
/// differ decides, and a prefix comes first. The recursive call is last, with the index moving up.
@TLAModel
struct LexicographicOrderHelper {
    private(set) var left: [Int] = [1, 2]
    private(set) var right: [Int] = [1, 3, 0]
    private(set) var ordered: Bool = false

    static func isLexLeq(_ lhs: [Int], _ rhs: [Int], _ index: Int) -> Bool {
        index == lhs.count || index == rhs.count
            ? lhs.count <= rhs.count
            : (lhs[index] < rhs[index] ? true
                : (lhs[index] > rhs[index] ? false : isLexLeq(lhs, rhs, index + 1)))
    }

    @Action("compare") mutating func compare() {
        ordered = Self.isLexLeq(left, right, 0)
    }

    // An independent action's statements run in order: `left = right; right = left` would leave both equal, so the
    // step writes the exchanged arrays as values.
    @Action("exchange") mutating func exchange() {
        left = [1, 3, 0]
        right = [1, 2]
    }
}
