import SwiftTLA
import SwiftTLAMacros

/// Computes the exact mathematical sum of Swift integers, or reports that the exact sum is outside the available integer range.
///
/// ## Why this matters
///
/// An intermediate integer sum can overflow even though the final mathematical result fits in the type.
/// For example, `Int.max + 1 - 1` fits in a Swift `Int` as a final sum. A left-to-right addition of the first two operands traps.
/// This model changes the order of addition in a way that preserves the exact sum and avoids a false overflow report.
///
/// ## Configuration and state
///
/// The host supplies the sorted `operands` and the inclusive `minimum` and `maximum` representable values. The configured range must include zero and every operand.
/// `negative` stores the operands less than zero. `nonnegative` stores positive or zero operands.
/// Both arrays use zero-based indexes. `total` starts at zero, `accumulated` counts accumulated operands, and `overflow` starts false.
///
/// ## Addition algorithm
///
/// The `cancel` step takes the last negative operand and last nonnegative operand and adds them together.
/// An addition of different signs fits within the configured range. The step removes both original operands and appends the combined value to the appropriate sign array.
/// Each such step reduces the total number of operands by one. The exact sum remains the same.
///
/// Once one sign array is empty, the remaining operands all have the same sign. The process moves on to `accumulate`.
/// `accumulate` reads those operands in order and checks `fits` before it adds the next value.
/// For a nonnegative operand, `total` cannot exceed `maximum - operand`. For a negative operand, `total` cannot be less than `minimum - operand`.
/// A same-sign sum moves only toward that end of the range. If an addition fails this check, later operands cannot bring the sum back into range.
/// The step sets `overflow` and the process finishes. Otherwise it returns the accumulated `total`.
///
/// `NativeMachineOperations.swift` constructs the generated machine for integer sums and runs it within `steps(for:cap:)`.
/// That bound counts at most one `cancel` for each operand but the last, one `accumulate` for each operand left, and the last
/// `cancel` and `accumulate`, which find nothing to do.
///
/// ## Independent mathematical evidence
///
/// The invariants also compute the original sum independently of the cancellation algorithm, using five base-one-billion digits.
/// The digits appear least significant first and represent signed totals modulo 10^45. A leading digit of at least 500 million denotes a negative sum.
/// This range is large enough for the mathematical sum of any Swift `Int` array, including the maximum number of elements and the magnitude of `Int.min`.
/// The helper functions encode signed operands, add their digit arrays with carry, and compare the signed results.
///
/// `cancellationConservesExactSum` checks that every cancellation preserves the independent sum.
/// `accumulationMatchesExactPrefix` checks that `total` equals the exact sum of the accumulated prefix.
/// `resultMatchesMathematicalSum` checks that overflow occurs exactly when the original sum is outside the range, and otherwise that the returned sum is exact.
/// The other invariants check the sign separation, representable total and completeness of accumulation. `terminates` requires the fold to finish: the process is weakly fair, and each step removes an operand or accumulates one.
@TLAModel
package struct NumericFold {
    let operands: [Int]
    let minimum: Int
    let maximum: Int
    private(set) var negative: [Int]
    private(set) var nonnegative: [Int]
    private(set) var total: Int = 0
    private(set) var accumulated: Int = 0
    private(set) var overflow: Bool = false

    init(operands: [Int], minimum: Int, maximum: Int) {
        self.operands = operands
        self.minimum = minimum
        self.maximum = maximum
        negative = operands.filter { operand in operand < 0 }
        nonnegative = operands.filter { operand in operand >= 0 }
    }

    @Assumption var validConfiguration: Bool {
        minimum <= 0 && maximum >= 0 && operands.allSatisfy { operand in operand >= minimum && operand <= maximum }
    }

    /// A step count strictly greater than any run takes: `count - 1` cancellations at most, an accumulation for
    /// each operand left, and a last `cancel` and `accumulate` that say false.
    static func steps(for count: Int, cap: Int) -> Int { count < cap - 3 ? count + 3 : cap }

    static func fits(total: Int, adding operand: Int, minimum: Int, maximum: Int) -> Bool {
        operand >= 0 ? total <= maximum - operand : total >= minimum - operand
    }

    /// Cancels opposite signs while both remain, then accumulates the same-sign rest.
    @Process private static func run() async throws {
        while try await cancel() {}
        while try await accumulate() {}
    }

    /// Combines the last negative and last nonnegative operand; says false once one sign is used up.
    @Step private mutating func cancel() -> Bool {
        if negative.isEmpty || nonnegative.isEmpty { return false }
        let combined = negative[negative.count - 1] + nonnegative[nonnegative.count - 1]
        negative.remove(at: negative.count - 1)
        nonnegative.remove(at: nonnegative.count - 1)
        if combined < 0 {
            negative.append(combined)
        } else {
            nonnegative.append(combined)
        }
        return true
    }

    /// Adds the next operand if the total stays in range; says false when every operand is in or one overflows.
    @Step private mutating func accumulate() -> Bool {
        if accumulated == negative.count + nonnegative.count { return false }
        let operand = accumulated < negative.count ? negative[accumulated] : nonnegative[accumulated - negative.count]
        if Self.fits(total: total, adding: operand, minimum: minimum, maximum: maximum) {
            total += operand
            accumulated += 1
            return true
        }
        overflow = true
        return false
    }

    @Invariant var cancelledOperandsKeepTheirSign: Bool {
        negative.allSatisfy { operand in operand < 0 && operand >= minimum }
            && nonnegative.allSatisfy { operand in operand >= 0 && operand <= maximum }
            && (position == .cancel || negative.isEmpty || nonnegative.isEmpty)
    }
    @Invariant var accumulationStaysRepresentable: Bool {
        total >= minimum && total <= maximum && accumulated >= 0 && accumulated <= negative.count + nonnegative.count
    }
    @Invariant var successAccumulatesEveryRemainingValue: Bool {
        position != .finished || overflow || accumulated == negative.count + nonnegative.count
    }

    /// Five digits of base one billion suffice for the exact sum of any Swift Int array: even Int.max
    /// members of magnitude 2^63 have total magnitude below 10^45 / 2. Each digit operation itself fits an Int.
    /// A signed sum is represented modulo 10^45, so a negative sum has a leading digit of at least 500 million.
    /// This independent witness adds the original operands in order, without the cancellation algorithm.
    static func encode(_ value: Int, digits: Int) -> [Int] {
        let residue = value % 1000000000
        let digit = residue < 0 ? residue + 1000000000 : residue
        let quotient = value / 1000000000 - (residue < 0 ? 1 : 0)
        return digits == 0 ? [] : [digit] + encode(quotient, digits: digits - 1)
    }

    static func addCodes(_ lhs: [Int], _ rhs: [Int], at: Int, carry: Int) -> [Int] {
        let column = at == lhs.count ? 0 : lhs[at] + rhs[at] + carry
        return at == lhs.count ? [] : [column % 1000000000] + addCodes(lhs, rhs, at: at + 1, carry: column / 1000000000)
    }

    func exactCode(_ values: [Int], count: Int) -> [Int] {
        count == 0 ? [0, 0, 0, 0, 0]
            : Self.addCodes(exactCode(values, count: count - 1), Self.encode(values[count - 1], digits: 5), at: 0, carry: 0)
    }

    static func codeLessOrEqual(_ lhs: [Int], _ rhs: [Int], digits: Int) -> Bool {
        digits == 0 || (lhs[digits - 1] == rhs[digits - 1] ? codeLessOrEqual(lhs, rhs, digits: digits - 1)
            : lhs[digits - 1] < rhs[digits - 1])
    }

    static func signedCodeLessOrEqual(_ lhs: [Int], _ rhs: [Int]) -> Bool {
        let lhsNegative = lhs[4] >= 500000000
        let rhsNegative = rhs[4] >= 500000000
        return lhsNegative == rhsNegative ? codeLessOrEqual(lhs, rhs, digits: 5) : lhsNegative
    }

    var originalCode: [Int] { exactCode(operands, count: operands.count) }
    @Invariant var cancellationConservesExactSum: Bool {
        originalCode == Self.addCodes(exactCode(negative, count: negative.count), exactCode(nonnegative, count: nonnegative.count), at: 0, carry: 0)
    }
    @Invariant var accumulationMatchesExactPrefix: Bool {
        accumulated >= 0 && accumulated <= negative.count + nonnegative.count
            && Self.encode(total, digits: 5) == exactCode(negative + nonnegative, count: accumulated)
    }
    @Invariant var resultMatchesMathematicalSum: Bool {
        let fits = Self.signedCodeLessOrEqual(Self.encode(minimum, digits: 5), originalCode)
            && Self.signedCodeLessOrEqual(originalCode, Self.encode(maximum, digits: 5))
        return position != .finished || (overflow == !fits && (overflow || Self.encode(total, digits: 5) == originalCode))
    }
    @Temporal var terminates: TemporalProperty { .eventually(position == .finished) }
}
