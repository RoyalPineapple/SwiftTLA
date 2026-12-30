import SwiftTLA
import SwiftTLAMacros

/// Does an inside run repeat, leave the checked scope or exceed the runtime guard?
/// Cycles go to the fair judge first. A partial scope gives no bound even if a known
/// chain exceeds the guard. Otherwise each state's length is zero at a sink and
/// one more than its longest successor's length elsewhere. Every reached state is a possible start.
///
/// Read the retained graph directly. A false bit excludes that occurrence (an input), without
/// shifting later edge numbers. States are numbered from one, with zero for the empty graph.
@TLAModel
package struct InsideRun {
    package enum Decision: String, CaseIterable, Sendable {
        case working, cycle, noBound, longest, pastGuard
    }

    package let count: Int
    package let offsets: [Int]
    package let targets: [Int]
    package let keeping: [Bool]
    package let limit: Int
    package let leavesScope: Bool

    private(set) package var decision: Decision = .working
    private(set) package var steps: Int = 0
    private(set) package var origin: Int = 0
    /// The next root to consider and the current tip of the depth-first walk.
    private(set) package var root: Int = 1
    private(set) package var current: Int = 0
    /// Unseen states have a negative cursor. A seen, unfinished state is on the current path.
    private(set) package var cursor: [Int]
    private(set) package var parent: [Int]
    private(set) package var finished: [Bool]
    private(set) package var length: [Int]

    init(count: Int, offsets: [Int], targets: [Int], keeping: [Bool], limit: Int, leavesScope: Bool) {
        self.count = count
        self.offsets = offsets
        self.targets = targets
        self.keeping = keeping
        self.limit = limit
        self.leavesScope = leavesScope
        cursor = Array(repeating: -1, count: count)
        parent = Array(repeating: 0, count: count)
        finished = Array(repeating: false, count: count)
        length = Array(repeating: 0, count: count)
    }

    /// Input slots keep their position in every witness but cannot extend a run.
    static func inside(_ turns: [Int]) -> [Bool] {
        turns.map { turn in turn >= 0 }
    }

    /// The app can stop sending at any reached state. From there a fair run
    /// of inside moves must always eventually reach an idle state.
    static func cycleClaim(graph: StateGraph, keeping: [Bool]) -> TemporalNode {
        let idle = (0..<graph.count).map { source in
            (graph.offsets[source]..<graph.offsets[(source + 1)]).allSatisfy { slot in !keeping[slot] }
        }
        return TemporalNode(kind: .alwaysEventually, children: 0, states: idle, moves: [], trigger: [])
    }

    /// Ruling out a fair cycle still leaves an unbounded delay on the physical
    /// cycle. A vacuous or unavailable judgment cannot decide either outcome.
    static func hasFairCycle(_ status: TemporalStatus) -> Bool? {
        status == .violated || status == .satisfied ? status == .violated : nil
    }

    /// The round robin guarantees progress for each turn only while the roster stays
    /// stable within a run. Inputs begin a fresh run and can change the roster.
    static func weakObligations(graph: StateGraph, keeping: [Bool], counts: [Int], turns: Int) -> [Int] {
        let steady = (0..<graph.count).allSatisfy { source in
            (graph.offsets[source]..<graph.offsets[(source + 1)]).allSatisfy { slot in
                !keeping[slot] || counts[source] == counts[graph.targets[slot] - 1]
            }
        }
        return steady ? (0..<turns).map { turn in turn } : [-1]
    }

    static func progresses(turn: Int, obligation: Int) -> Bool {
        turn >= 0 && (obligation == -1 || turn == obligation)
    }

    @Assumption var rowsAreAligned: Bool {
        count >= 0 && limit >= 0 && offsets.count == count + 1
            && offsets[0] == 0 && offsets[count] == targets.count && keeping.count == targets.count
            && (0..<count).allSatisfy { state in offsets[state] <= offsets[(state + 1)] }
            && (0..<targets.count).allSatisfy { slot in targets[slot] >= 1 && targets[slot] <= count }
    }

    @Process private static func run() async throws {
        while try await advance() {
        }
    }

    /// One root, one physical edge, or one return. A returning child contributes its completed
    /// length to its parent, so even edges shared by many runs need only one scan.
    @Step private mutating func advance() -> Bool {
        if current == 0 {
            if root > count {
                decision = leavesScope ? .noBound : (steps > limit ? .pastGuard : .longest)
                return false
            }
            if cursor[root - 1] < 0 { discover(root) }
            root += 1
            return true
        }
        let edge = cursor[current - 1]
        if edge < offsets[current] {
            cursor[current - 1] += 1
            if keeping[edge] {
                let target = targets[edge]
                if cursor[target - 1] < 0 {
                    discover(target)
                } else if !finished[target - 1] {
                    decision = .cycle
                    return false
                } else {
                    extendRun(to: target)
                }
            }
            return true
        }

        let state = current
        finished[state - 1] = true
        let distance = length[state - 1]
        if distance > steps || (distance == steps && (origin == 0 || state < origin)) {
            origin = state
            steps = distance
        }
        current = parent[state - 1]
        if current != 0 { extendRun(to: state) }
        return true
    }

    private mutating func discover(_ state: Int) {
        parent[state - 1] = current
        cursor[state - 1] = offsets[state - 1]
        current = state
    }

    private mutating func extendRun(to state: Int) {
        if length[state - 1] + 1 > length[current - 1] {
            length[current - 1] = length[state - 1] + 1
        }
    }

    /// A finite answer needs both an upper bound along every retained edge and a move realizing
    /// the bound wherever it is positive.
    @Invariant var finishedLengthsAreExact: Bool {
        (0..<count).allSatisfy { state in
            !finished[state] || (
                (offsets[state]..<offsets[(state + 1)]).allSatisfy { edge in
                    !keeping[edge] || (finished[targets[edge] - 1] && length[state] > length[targets[edge] - 1])
                } && (length[state] == 0 || (offsets[state]..<offsets[(state + 1)]).contains { edge in
                    keeping[edge] && length[state] == length[targets[edge] - 1] + 1
                })
            )
        }
    }

    @Invariant var cycleClosesOnAnActiveState: Bool {
        decision != .cycle || (current > 0 && !finished[current - 1]
            && cursor[current - 1] > offsets[current - 1] && keeping[cursor[current - 1] - 1]
            && cursor[targets[cursor[current - 1] - 1] - 1] >= 0
            && !finished[targets[cursor[current - 1] - 1] - 1])
    }

    @Invariant var verdictUsesTheFirstMaximum: Bool {
        decision == .working || decision == .cycle || (
            (decision == .noBound) == leavesScope
                && (decision == .pastGuard) == (!leavesScope && steps > limit)
                && (count == 0 ? (steps == 0 && origin == 0)
                    : (origin >= 1 && origin <= count && length[origin - 1] == steps))
                && (0..<count).allSatisfy { state in
                    finished[state] && length[state] <= steps && (state + 1 >= origin || length[state] < steps)
                }
        )
    }

    @Temporal var terminates: TemporalProperty { .eventually(position == .finished) }
}

extension InsideRun.Configuration {
    /// One root and return per state, one scan per occurrence, then the answer and process exit.
    package var stepBound: Int { targets.count + 2 * count + 3 }
}
