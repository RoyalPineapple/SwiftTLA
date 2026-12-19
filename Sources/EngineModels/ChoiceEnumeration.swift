import SwiftTLA
import SwiftTLAMacros

/// The order in which a step runs the author's method once for each combination of its `#oneOf` choices.
///
/// A run follows a script: the index each choice takes, in the order the method asks, and index zero once the script
/// ends. After a run, `nextScript(taken:sizes:)` gives the script of the next run in odometer order: what the run took,
/// with its last choice that has another value moved on and the choices after it dropped. `hasNext(taken:sizes:)` is
/// false when no choice has another value: every combination has run. `ChoiceScript` calls these two functions.
///
/// The claims check them against every way a method can ask. A method's choices form a tree, given by the
/// configuration: node 1 is the start of a run, and a node with `offered[n] > 0` asks a choice among that many values,
/// whose children are nodes `first[n]` through `first[n] + offered[n] - 1`. A node with no values offered ends the run.
/// A later choice can offer a different number of values, or none, depending on the earlier ones, as a `#oneOf` over
/// a value the method computed does. The model runs the method's runs one after another and counts the runs that end
/// at each node: every run ends somewhere new (`noCombinationRunsTwice`), and when the enumeration stops every end has
/// been reached (`everyCombinationRuns`).
///
/// The steps of `ChoiceScript.advance` (ChoiceScript.swift) and where each one is here:
///
/// | Statement of `advance`                                         | Here |
/// |----------------------------------------------------------------|------|
/// | `while let last = run.taken.last`                              | `lastMovable`: from the last choice back |
/// | `if last + 1 < run.sizes[run.taken.count - 1]`                 | `lastMovable`: the first choice from the end with another value |
/// | `run.taken[run.taken.count - 1] = last + 1`, `swap(&run.script, &run.taken)` | `nextScript` |
/// | `run.taken.removeLast()`                                       | `nextScript`: the choices after it are dropped |
/// | `return false`                                                 | `hasNext` is false |
@Fair
@TLAModel
package struct ChoiceEnumeration {
    package enum Phase: String, CaseIterable, Sendable {
        case running, done
    }

    /// For each node of the choice tree, how many values it offers; zero ends a run.
    package let offered: [Int]
    /// For each node, its first child: the node index zero leads to.
    package let first: [Int]

    /// The script of the run in progress.
    private(set) package var script: [Int] = []
    /// The indices the run in progress has taken, in order.
    private(set) package var taken: [Int] = []
    /// The number of values each choice of the run in progress offered.
    private(set) package var sizes: [Int] = []
    /// The node the run in progress has reached.
    private(set) package var node: Int = 1
    /// For each node, the number of runs that ended there.
    private(set) package var ended: [Int]
    private(set) package var phase: Phase = .running

    init(offered: [Int], first: [Int]) {
        self.offered = offered
        self.first = first
        ended = Array(repeating: 0, count: offered.count)
    }

    // A tree: every child is a later node, and every node but the first is the child of exactly one choice.
    @Assumption var validConfiguration: Bool {
        offered.count >= 1 && first.count == offered.count
            && (0..<offered.count).allSatisfy { place in
                offered[place] >= 0
                    && (offered[place] == 0
                        || (first[place] > place + 1 && first[place] + offered[place] - 1 <= offered.count))
            }
            && (2..<offered.count + 1).allSatisfy { place in
                (0..<offered.count).filter { parent in
                    offered[parent] > 0 && first[parent] <= place && place < first[parent] + offered[parent]
                }.count == 1
            }
    }

    /// The position after the last choice, counting from one, that has another value, from position `from` back; zero
    /// when none has.
    static func lastMovable(taken: [Int], sizes: [Int], from: Int) -> Int {
        from == 0 ? 0 : (taken[from - 1] + 1 < sizes[from - 1] ? from : lastMovable(taken: taken, sizes: sizes, from: from - 1))
    }

    /// Whether a run that took `taken` among `sizes` values has a next run.
    static func hasNext(taken: [Int], sizes: [Int]) -> Bool {
        lastMovable(taken: taken, sizes: sizes, from: taken.count) > 0
    }

    /// The script of the run after one that took `taken` among `sizes` values. Only when `hasNext` is true.
    static func nextScript(taken: [Int], sizes: [Int]) -> [Int] {
        let moved = lastMovable(taken: taken, sizes: sizes, from: taken.count)
        return (1..<moved + 1).map { position in position == moved ? taken[position - 1] + 1 : taken[position - 1] }
    }

    /// The run in progress asks its next choice and takes the value its script names, or the first.
    @Action mutating func ask() throws {
        try #when(phase == .running && offered[node - 1] > 0)
        let index = taken.count < script.count ? script[taken.count] : 0
        taken.append(index)
        sizes.append(offered[node - 1])
        node = first[node - 1] + index
    }

    /// The run in progress ends; the next one starts, or the enumeration stops.
    @Action mutating func endRun() throws {
        try #when(phase == .running && offered[node - 1] == 0)
        ended[node - 1] += 1
        if Self.hasNext(taken: taken, sizes: sizes) {
            script = Self.nextScript(taken: taken, sizes: sizes)
            taken = []
            sizes = []
            node = 1
        } else {
            phase = .done
        }
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws {
        try #when(phase == .done)
    }

    // A script only names a value its choice offers.
    @Invariant var scriptNamesOfferedValues: Bool {
        taken.count == sizes.count
            && (0..<taken.count).allSatisfy { position in taken[position] >= 0 && taken[position] < sizes[position] }
    }

    @Invariant var noCombinationRunsTwice: Bool {
        (0..<offered.count).allSatisfy { place in ended[place] <= 1 }
    }

    @Invariant var everyCombinationRuns: Bool {
        phase != .done || (0..<offered.count).allSatisfy { place in offered[place] > 0 || ended[place] == 1 }
    }

    @Temporal var terminates: TemporalProperty { .eventually(phase == .done) }
}
