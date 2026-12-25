// The concrete checker uses sequences for its frontier and predecessor tree.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/TLC/TestGraphs.tla
import SwiftTLA
import SwiftTLAMacros

@Fair
@TLAName("TestGraphs") @TLAModel
package struct OrderedGraphChecker {
    /// Upstream `state`: `null` before the first node, then the node being scanned or expanded.
    package enum Current: Hashable, Sendable {
        case null
        case node(Int)
    }

    /// A tree edge from the node that discovered `target`; the field names are those of the abstract checker's edge.
    package struct Edge: Hashable, Sendable {
        package let source: Int
        package let target: Int
    }

    package let initials: Set<Int>
    package let violations: Set<Int>
    package let graph: [Set<Int>]
    package let witnesses: Set<[Int]>
    @TLAName("K") package let workers: Int

    /// The unexplored nodes, in the order the checker dequeues them.
    @TLAName("S") private(set) package var unexplored: [Int]
    /// The nodes already explored.
    @TLAName("C") private(set) package var explored: Set<Int> = []
    private(set) package var state: Current = .null
    private(set) package var successors: Set<Int> = []
    /// The one-based position in `unexplored` of the next initial node to scan.
    @TLAName("i") private(set) package var nextInitial: Int = 1
    private(set) package var counterexample: [Int] = []
    @TLAName("T") private(set) package var tree: [Edge] = []
    @TLAName("L") private(set) package var levels: [Int: Int] = [:]

    init(initials: Set<Int>, violations: Set<Int>, graph: [Set<Int>], witnesses: Set<[Int]>, workers: Int) {
        self.initials = initials
        self.violations = violations
        self.graph = graph
        self.witnesses = witnesses
        self.workers = workers
        unexplored = #anyOf(Array.all(of: initials, counts: initials.count...initials.count).filter { permutation in
            initials.allSatisfy { node in permutation.contains(node) }
        })
    }

    /// Upstream's PlusCal `ModelChecker`. A violation found while scanning the initial nodes, a deadlock, or a
    /// violating successor each go to `trc`, which rebuilds the counterexample. An exhausted frontier is done.
    @TLAName("ModelChecker") @Process
    private static func modelChecker() async throws {
        if try await scan() {
            try await finishScan()
            while true {
                guard let deadlocked = try await dequeue() else { return }
                if deadlocked { break }
                if try await visit() { break }
            }
        }
        try await trace()
    }

    /// Scans one initial node. Completes with `true` once every initial node is scanned, or `false` at a violation.
    @TLAName("init") @Step private mutating func scan() -> Progress<Bool> {
        guard nextInitial <= unexplored.count else { return .completed(true) }
        let node = unexplored[nextInitial - 1]
        state = .node(node)
        explored.insert(node)
        levels.updateValue(0, forKey: node)
        nextInitial += 1
        if violations.contains(node) {
            counterexample = [node]
            return .completed(false)
        }
        return .pending
    }

    @TLAName("initPost") @Step private mutating func finishScan() {
        assert(explored == Set(unexplored))
    }

    /// Takes one of the first `K` unexplored nodes. Returns `nil` when none is left, and whether the node is a deadlock.
    @TLAName("scsr") @Step private mutating func dequeue() throws -> Bool? {
        if unexplored.isEmpty { return nil }
        let limit = workers <= unexplored.count ? workers : unexplored.count
        let position = try #oneOf(1...limit)
        let index = position - 1
        let node = unexplored[index]
        let neighbors = graph[node - 1].subtracting([node])
        state = .node(node)
        unexplored.remove(at: index)
        successors = neighbors.subtracting(explored)
        if neighbors.isEmpty {
            counterexample = [node]
            return true
        }
        return false
    }

    /// Visits one successor of the dequeued node. Completes with `false` when none is left, or `true` at a violation.
    @TLAName("each") @Step private mutating func visit() throws -> Progress<Bool> {
        if successors.isEmpty { return .completed(false) }
        let node = try #oneOf(successors)
        // `scsr` stored the node whose successors these are.
        switch state {
        case .node(let parent):
            successors.remove(node)
            explored.insert(node)
            unexplored.append(node)
            tree.append(Edge(source: parent, target: node))
            levels.updateValue(Self.level(of: parent, in: levels) + 1, forKey: node)
            if violations.contains(node) {
                counterexample = [parent, node]
            }
        default: break
        }
        if state != .null && violations.contains(node) { return .completed(true) }
        return .pending
    }

    @TLAName("trc") @Step private mutating func trace() -> Progress<Void> {
        if initials.contains(counterexample[0]) {
            assert(!counterexample.isEmpty)
            return .completed()
        }
        let incoming = tree.filter { edge in edge.target == counterexample[0] }
        counterexample = [incoming[0].source] + counterexample
        return .pending
    }

    @TLAName("Termination") @Temporal var termination: TemporalProperty { .eventually(position == .finished) }

    @TLAName("Live") @Temporal var live: TemporalProperty {
        .conditional(!violations.isEmpty, then: .eventuallyAlways(witnesses.contains(counterexample)
            && (workers != 1 || witnesses.allSatisfy { path in counterexample.count <= path.count })), else: .always(true))
    }

    var frontier: Set<Int> { Set(unexplored) }

    /// `L[node]` for a node of `C`. `L` gains a key when `C` gains the node, so its keys are `C` and grow during
    /// a run. Every visited node has a level.
    static func level(of node: Int, in levels: [Int: Int]) -> Int {
        levels[node, default: 0]
    }

    var startsAtLevelZero: Bool {
        position == .scan || position == .finishScan || (position == .dequeue && successors.isEmpty && explored == frontier)
    }

    /// The successors still to visit, with the node that found them. `successors` is empty until `scsr` stores a node.
    var pending: Set<Triple<Int, Int, Int>> {
        switch state {
        case .null: Set<Triple<Int, Int, Int>>()
        case .node(let current):
            Set(successors.map { node in
                Triple(first: startsAtLevelZero ? 0 : Self.level(of: current, in: levels) + 1, second: node, third: current)
            })
        }
    }

    var predecessors: Set<Edge> {
        switch state {
        case .null: Set(tree)
        case .node(let current): Set(tree).union(Set(successors.map { node in Edge(source: current, target: node) }))
        }
    }

    @TLAName("Refinement") @Refinement
    var abstract: AbstractGraphChecker {
        AbstractGraphChecker(
            initials: initials, violations: violations, graph: graph, s: SwiftTLA.formalProjection(frontier), c: explored,
            successors: SwiftTLA.formalProjection(pending), done: SwiftTLA.formalProjection(!counterexample.isEmpty),
            tree: SwiftTLA.formalProjection(predecessors), counterexample: counterexample, levels: levels
        )
    }
}
