import SwiftTLA
import SwiftTLAMacros

/// Selects the first minimum witness key, in lexicographic order. A lasso's key begins with the number of prefix
/// states and the number of cycle edges, followed by its state numbers and then its action ranks. A safety prefix
/// has only its length as the key. A zero-length key means no candidate has been seen.
///
/// The caller streams candidates from the existing component, fair-cycle and shortest-trace searches, keeping only
/// the key of the current selection and its witness. `prefers` decides whether to replace that selection. The model
/// runs the same decision over a configured sequence and checks the first-minimum contract at every position.
@Fair
@TLAModel
package struct WitnessSelection {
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
