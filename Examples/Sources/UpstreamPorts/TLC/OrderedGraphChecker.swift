// The concrete checker uses sequences for its frontier and predecessor tree.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/TLC/TestGraphs.tla
import SwiftTLA
import SwiftTLAMacros

@Fair
@TLAName("TestGraphs") @TLAModel
package struct OrderedGraphChecker {
    /// The PlusCal labels; each raw value is the upstream `pc` string.
    package enum Label: String, CaseIterable, Sendable {
        case scan = "init", finishScan = "initPost", dequeue = "scsr", visit = "each", trace = "trc", done = "Done"
    }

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

    private(set) package var pc: Label = .scan
    @TLAName("S") private(set) package var s: [Int]
    @TLAName("C") private(set) package var c: Set<Int> = []
    private(set) package var state: Current = .null
    private(set) package var successors: Set<Int> = []
    private(set) package var i: Int = 1
    private(set) package var counterexample: [Int] = []
    @TLAName("T") private(set) package var tree: [Edge] = []
    @TLAName("L") private(set) package var levels: [Int: Int] = [:]

    init(initials: Set<Int>, violations: Set<Int>, graph: [Set<Int>], witnesses: Set<[Int]>, workers: Int) {
        self.initials = initials
        self.violations = violations
        self.graph = graph
        self.witnesses = witnesses
        self.workers = workers
        s = #anyOf(Array.all(of: initials, counts: initials.count...initials.count).filter { permutation in
            initials.allSatisfy { node in permutation.contains(node) }
        })
    }

    @TLAName("init") @Action mutating func scan() throws {
        try #when(pc == .scan)
        if i <= s.count {
            let node = s[i - 1]
            state = .node(node)
            c.insert(node)
            levels.updateValue(0, forKey: node)
            i += 1
            if violations.contains(node) {
                counterexample = [node]
                pc = .trace
            }
        } else {
            pc = .finishScan
        }
    }

    @TLAName("initPost") @Action mutating func finishScan() throws {
        try #when(pc == .finishScan)
        assert(c == Set(s))
        pc = .dequeue
    }

    @TLAName("scsr") @Action mutating func dequeue() throws {
        try #when(pc == .dequeue)
        if s.isEmpty {
            assert(s.isEmpty)
            pc = .done
        } else {
            let limit = workers <= s.count ? workers : s.count
            let position = try #oneOf(1...limit)
            let index = position - 1
            let node = s[index]
            let neighbors = graph[node - 1].subtracting([node])
            state = .node(node)
            s.remove(at: index)
            successors = neighbors.subtracting(c)
            if neighbors.isEmpty {
                counterexample = [node]
                pc = .trace
            } else {
                pc = .visit
            }
        }
    }

    @TLAName("each") @Action mutating func visit() throws {
        try #when(pc == .visit)
        if successors.isEmpty {
            pc = .dequeue
        } else {
            let node = try #oneOf(successors)
            // `scsr` stored the node whose successors these are.
            switch state {
            case .node(let parent):
                successors.remove(node)
                c.insert(node)
                s.append(node)
                tree.append(Edge(source: parent, target: node))
                levels.updateValue(Self.level(of: parent, in: levels) + 1, forKey: node)
                if violations.contains(node) {
                    counterexample = [parent, node]
                    pc = .trace
                }
            default: break
            }
        }
    }

    @TLAName("trc") @Action mutating func trace() throws {
        try #when(pc == .trace)
        if initials.contains(counterexample[0]) {
            assert(!counterexample.isEmpty)
            pc = .done
        } else {
            let incoming = tree.filter { edge in edge.target == counterexample[0] }
            counterexample = [incoming[0].source] + counterexample
        }
    }

    @TLAName("Terminating") @Action mutating func stop() throws { try #when(pc == .done) }

    @TLAName("Termination") @Temporal var termination: TemporalProperty { .eventually(pc == .done) }

    @TLAName("Live") @Temporal var live: TemporalProperty {
        .conditional(!violations.isEmpty, then: .eventuallyAlways(witnesses.contains(counterexample)
            && (workers != 1 || witnesses.allSatisfy { path in counterexample.count <= path.count })), else: .always(true))
    }

    var frontier: Set<Int> { Set(s) }

    /// `L[node]` for a node of `C`. `L` gains a key when `C` gains the node, so its keys are `C` and grow during
    /// a run. Every visited node has a level.
    static func level(of node: Int, in levels: [Int: Int]) -> Int {
        levels[node, default: 0]
    }

    var startsAtLevelZero: Bool {
        pc == .scan || pc == .finishScan || (pc == .dequeue && successors.isEmpty && c == frontier)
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
    var abstract: (configuration: AbstractGraphChecker.Configuration, state: AbstractGraphChecker.State) {
        (configuration: .init(initials: initials, violations: violations, graph: graph),
         state: .init(s: SwiftTLA.formalProjection(frontier), c: c, successors: SwiftTLA.formalProjection(pending),
                      done: SwiftTLA.formalProjection(!counterexample.isEmpty), tree: SwiftTLA.formalProjection(predecessors),
                      counterexample: counterexample, levels: levels))
    }
}
