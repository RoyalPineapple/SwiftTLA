import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// A ledger whose guard, steps and invariants call recursive helper functions.
///
/// `total` recurses with the addition after the call; `totalFrom` recurses as its last act (a tail call), with an
/// accumulator; `length` drops the last entry; `isEven` and `isOdd` call each other. Each body indexes a Swift
/// array from 0. The entries only grow, so a settled balance never exceeds their total.
@TLAModel(.fixture)
enum RecursiveHelperLedger {
    @_FixtureState struct State {
        var entries: [Int] = [2, 1]
        var balance: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case post
        case settle
    }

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

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "RecursiveHelperLedger") { state in
            Do(Action.post) {
                Guard(total(state.entries) < 6)
                state.entries.set(state.entries.appending(1))
            }
            Do(Action.settle) {
                state.balance.set(totalFrom(state.entries, 0))
            }
            Invariant("BalanceNeverExceedsTheEntries") {
                state.balance <= total(state.entries) && length(state.entries) >= 2
            }
            Invariant("ParityIsDecided") {
                isEven(state.balance) != isOdd(state.balance)
            }
        }
    }
}

/// Two recursions that never end: from 0, `number` never falls below 0. `climb` adds after its call, so the machine
/// keeps a pending return for each call; `spin` calls itself last, so the machine runs it as a loop.
@TLAModel(.fixture)
enum RunawayRecursiveHelper {
    @_FixtureState struct State {
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case climb
        case spin
    }

    static func climb(_ number: Int) -> Int {
        number < 0 ? 0 : 1 + climb(number + 1)
    }

    static func spin(_ number: Int) -> Int {
        number < 0 ? 0 : spin(number + 1)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "RunawayRecursiveHelper") { state in
            Do(Action.climb) {
                state.result.set(climb(state.result))
            }
            Do(Action.spin) {
                state.result.set(spin(state.result))
            }
        }
    }
}

/// Deep recursions: 4,000 calls fit under the evaluation depth limit (4,096), 10,000 do not. `countDown` calls
/// itself last; `height` adds after its call.
@TLAModel(.fixture)
enum DeepRecursiveHelper {
    @_FixtureState struct State {
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case countWithinTheLimit
        case countBeyondTheLimit
        case measureWithinTheLimit
    }

    static func countDown(_ remaining: Int, _ counted: Int) -> Int {
        remaining == 0 ? counted : countDown(remaining - 1, counted + 1)
    }

    static func height(_ remaining: Int) -> Int {
        remaining == 0 ? 0 : 1 + height(remaining - 1)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "DeepRecursiveHelper") { state in
            Do(Action.countWithinTheLimit) {
                state.result.set(countDown(4000, state.result))
            }
            Do(Action.countBeyondTheLimit) {
                state.result.set(countDown(10000, state.result))
            }
            Do(Action.measureWithinTheLimit) {
                state.result.set(height(4000 + state.result))
            }
        }
    }
}

/// ZSequences' `IsLexLeq`, written as a recursive helper over Swift arrays: the first index where the arrays
/// differ decides, and a prefix comes first. The recursive call is last, with the index moving up.
@TLAModel(.fixture)
enum LexicographicOrderHelper {
    @_FixtureState struct State {
        var left: [Int] = [1, 2]
        var right: [Int] = [1, 3, 0]
        var ordered: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case compare
        case exchange
    }

    static func isLexLeq(_ lhs: [Int], _ rhs: [Int], _ index: Int) -> Bool {
        index == lhs.count || index == rhs.count
            ? lhs.count <= rhs.count
            : (lhs[index] < rhs[index] ? true
                : (lhs[index] > rhs[index] ? false : isLexLeq(lhs, rhs, index + 1)))
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "LexicographicOrderHelper") { state in
            Do(Action.compare) {
                state.ordered.set(isLexLeq(state.left, state.right, 0))
            }
            // The statements of a step run in order, as in PlusCal: `left := right; right := left` would leave
            // both equal, so the step writes the exchanged arrays as values.
            Do(Action.exchange) {
                state.left.set([1, 3, 0])
                state.right.set([1, 2])
            }
        }
    }
}
