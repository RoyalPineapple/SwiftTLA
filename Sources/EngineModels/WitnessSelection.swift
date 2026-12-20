import SwiftTLA
import SwiftTLAMacros

/// Keeps the earliest candidate whose ordered key is smallest among all the candidates examined so far.
///
/// ## Why this matters
///
/// A property can fail along several paths. The checker needs a stable rule for selecting a useful counterexample.
/// A safety prefix is a finite path to a failure. A lasso is a finite prefix followed by a cycle that repeats to demonstrate an infinite temporal failure.
/// The caller can produce many candidates without keeping all their paths in memory.
///
/// The product uses `WitnessSelection` to compare each candidate with the current best candidate.
/// `LivenessChecker.swift` uses the ordering for lasso witnesses. `ModelCheckChild.swift` also uses its length and tie helpers for its result selection.
///
/// ## Keys and ordering
///
/// The caller builds arrays of integer ranks. A candidate lasso key begins with the number of prefix states and the number of cycle edges.
/// The following entries are state ranks, then action ranks. A safety-prefix key has only the prefix length.
/// If lengths already differ, the caller compares those ranks without constructing the remaining keys.
/// With equal lengths, the caller compares concrete state paths by their state ranks. When the concrete paths coincide, it then compares action ranks.
/// If different concrete paths have equal state ranks, the earlier candidate survives that tie.
///
/// Lexicographic order means the first differing entry decides which key is smaller. If the common prefix agrees, the shorter key is smaller.
/// For example, `[2, 9]` precedes `[3, 0]` because its first entry is smaller. `[2]` precedes `[2, 9]` because its common prefix agrees and it is shorter.
/// The empty incumbent means no candidate has yet been selected. Actual candidate keys must be nonempty.
/// `prefers` replaces an incumbent only for a strictly earlier key or the first available candidate. Identical keys retain the earlier candidate.
/// `firstDifference` finds the first differing position by splitting the common range, so recursion depth grows logarithmically with long keys.
///
/// ## State and checks
///
/// The configuration supplies `keys` in the candidate order. `considered` counts the examined candidates and `selected` is the one-based index of the current selection.
/// Zero means no selection. `consider` processes one more candidate and uses the same `prefers` helper as the runtime.
/// `finish` requires that the model has considered every key.
///
/// `firstMinimumOfConsidered` independently specifies that the chosen key is no later than every key in the considered prefix.
/// It also requires the earliest index among equal keys. Its order check compares equal prefixes and differing positions directly, independently of the search helper.
/// Other claims check the length, tie and ranking decisions. `finishedConsidersEveryKey` requires completeness, and `terminates` requires the finite scan to finish.
/// The caller retains the actual witness corresponding to the chosen key. The component, fair-cycle and shortest-trace engines supply those witnesses.
@Fair
@TLAModel
package struct WitnessSelection {
    package enum Ranking: String, CaseIterable, Sendable {
        case lengths, states, actions
    }

    package let keys: [[Int]]
    private(set) package var considered: Int = 0
    private(set) package var selected: Int = 0
    private(set) package var finished: Bool = false

    @Assumption var validKeys: Bool { keys.allSatisfy { key in !key.isEmpty } }

    /// The first differing position in a shared index range, or its end. Split the range so the call stack grows only
    /// logarithmically with long witnesses, and stop scanning once the first difference is found.
    static func firstDifference(_ lhs: [Int], _ rhs: [Int], from: Int, to: Int) -> Int {
        let middle = from + (to - from) / 2
        let left = from + 1 < to ? firstDifference(lhs, rhs, from: from, to: middle) : to
        return from == to ? to : (from + 1 == to ? (lhs[from] == rhs[from] ? to : from)
            : (left < middle ? left : firstDifference(lhs, rhs, from: middle, to: to)))
    }

    /// The empty incumbent represents no selection. Otherwise only a strictly earlier key replaces it.
    package static func prefers(_ candidate: [Int], over incumbent: [Int]) -> Bool {
        let common = candidate.count < incumbent.count ? candidate.count : incumbent.count
        let first = firstDifference(candidate, incumbent, from: 0, to: common)
        return incumbent.isEmpty || (first == common ? candidate.count < incumbent.count : candidate[first] < incumbent[first])
    }

    /// Materialize only the distinguishing part of a witness key. Equivalent state ranks do not justify comparing
    /// action ranks on two distinct concrete state paths; the earlier candidate survives that tie.
    package static func ranking(hasIncumbent: Bool, lengthsEqual: Bool, statesEqual: Bool) -> Ranking {
        !hasIncumbent || !lengthsEqual ? .lengths : (statesEqual ? .actions : .states)
    }

    package static func needsTextComparison(candidateLength: Int, incumbentLength: Int) -> Bool {
        candidateLength == incumbentLength
    }

    package static func prefersLengthThenOrder(candidateLength: Int, incumbentLength: Int, candidateEarlier: Bool) -> Bool {
        Self.prefers([candidateLength, candidateEarlier ? 0 : 1], over: [incumbentLength, 1])
    }

    @Invariant var lengthAndTieHonorWitnessOrder: Bool {
        (0..<3).allSatisfy { candidate in
            (0..<3).allSatisfy { incumbent in
                [false, true].allSatisfy { earlier in
                    Self.needsTextComparison(candidateLength: candidate, incumbentLength: incumbent) == (candidate == incumbent)
                        && Self.prefersLengthThenOrder(candidateLength: candidate, incumbentLength: incumbent, candidateEarlier: earlier)
                            == (candidate < incumbent || (candidate == incumbent && earlier))
                }
            }
        }
    }

    @Invariant var rankingHonorsWitnessOrder: Bool {
        [false, true].allSatisfy { incumbent in
            [false, true].allSatisfy { lengths in
                [false, true].allSatisfy { states in
                    let selected = Self.ranking(hasIncumbent: incumbent, lengthsEqual: lengths, statesEqual: states)
                    return (selected == .lengths) == (!incumbent || !lengths)
                        && (selected == .states) == (incumbent && lengths && !states)
                        && (selected == .actions) == (incumbent && lengths && states)
                }
            }
        }
    }

    @Action mutating func consider() throws {
        try #when(!finished && considered < keys.count)
        let next = considered + 1
        let incumbent = selected == 0 ? [] : keys[selected - 1]
        if Self.prefers(keys[next - 1], over: incumbent) {
            selected = next
        }
        considered = next
    }

    @Action mutating func finish() throws {
        try #when(!finished && considered == keys.count)
        finished = true
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws {
        try #when(finished)
    }

    /// Independently specifies the order: either an identical prefix with fewer elements (or the same key), or a
    /// position that is strictly smaller while every earlier position agrees.
    func noLater(_ lhs: [Int], than rhs: [Int]) -> Bool {
        let common = lhs.count < rhs.count ? lhs.count : rhs.count
        let equalPrefix = (0..<common).allSatisfy { position in lhs[position] == rhs[position] }
        return (equalPrefix && lhs.count <= rhs.count) || (0..<common).contains { position in
            lhs[position] < rhs[position] && (0..<position).allSatisfy { earlier in lhs[earlier] == rhs[earlier] }
        }
    }

    @Invariant var firstMinimumOfConsidered: Bool {
        considered >= 0 && considered <= keys.count
            && (considered == 0 ? selected == 0 : selected > 0 && selected <= considered
                && (1..<considered + 1).allSatisfy { candidate in
                    noLater(keys[selected - 1], than: keys[candidate - 1])
                        && (keys[selected - 1] != keys[candidate - 1] || selected <= candidate)
                })
    }

    @Invariant var finishedConsidersEveryKey: Bool { !finished || considered == keys.count }
    @Temporal var terminates: TemporalProperty { .eventually(finished) }
}
