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
    /// a run: `L` stays a dictionary, and its one value at `node` is read as that value among its values.
    static func level(of node: Int, in levels: [Int: Int]) -> Int {
        #choose(from: Set(levels.values)) { found in levels[node] == found }
    }

    var startsAtLevelZero: Bool {
        pc == .scan || pc == .finishScan || (pc == .dequeue && successors.isEmpty && c == frontier)
    }

    /// The successors still to visit, with the node that found them. `successors` is empty until `scsr` stores a node.
    var pending: Set<AbstractGraphChecker.Pending> {
        switch state {
        case .null: Set<AbstractGraphChecker.Pending>()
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

package enum OrderedGraphCheckerChecks {
    package typealias Run = OrderedGraphChecker.Machine.ValidationScenario

    package static var graph1: Run {
        get throws {
            .run("Graph1",
                     configuration: .init(initials: [1, 2], violations: [4], graph: [[1, 2], [1, 3], [4], [3]], witnesses: Set<[Int]>([[2, 3, 4]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph1a: Run {
        get throws {
            .run("Graph1a",
                     configuration: .init(initials: [3], violations: [1], graph: [[1, 2], [1, 3], [4], [3]], witnesses: Set<[Int]>([]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Refinement],
                     expectingViolations: [.Live])
        }
    }

    package static var graph2: Run {
        get throws {
            .run("Graph2",
                     configuration: .init(initials: [1, 3], violations: [2, 5], graph: [[1, 2], [1], [4, 5], [], []], witnesses: Set<[Int]>([[1, 2], [3, 5]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph3: Run {
        get throws {
            .run("Graph3",
                     configuration: .init(initials: [2], violations: [1], graph: [[1, 2], [2, 3], [3, 4], [1, 4]], witnesses: Set<[Int]>([[2, 3, 4, 1]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph4: Run {
        get throws {
            .run("Graph4",
                     configuration: .init(initials: [1, 2, 3], violations: [8], graph: [[3], [4], [5], [6], [7], [7], [8, 9], [], [4]], witnesses: Set<[Int]>([[2, 4, 6, 7, 8], [3, 5, 7, 8]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph5: Run {
        get throws {
            .run("Graph5",
                     configuration: .init(initials: [9], violations: [8], graph: [[4, 2], [3], [4], [5], [6], [7], [8], [9], [2]], witnesses: Set<[Int]>([[9, 2, 3, 4, 5, 6, 7, 8]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph6: Run {
        get throws {
            .run("Graph6",
                     configuration: .init(initials: [5], violations: [2], graph: [[2, 4, 5], [2], [1], [4], [3]], witnesses: Set<[Int]>([[5, 3, 1, 2]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var upstream: Run {
        get throws {
            .run("Upstream",
                     configuration: .init(initials: [1], violations: [50], graph: [[8, 35], [15, 46, 22, 23, 50], [20, 26, 34], [5, 18, 28, 37, 43], [18, 28], [44], [14, 29], [42, 45], [20, 49], [10, 12, 31, 47], [1, 8, 29, 30, 35, 42], [22, 31], [10, 12, 22, 27], [23, 24, 48], [9, 22, 49], [9, 35, 50], [10], [21, 25, 39], [7, 29, 33, 43], [16, 41], [], [4, 36, 39, 47], [7], [12, 22, 23], [5, 6, 39, 44], [3, 35], [10, 13, 17], [6, 25, 33, 32, 43], [23, 30, 40, 45], [23, 50], [24, 38], [19, 33], [6, 7, 14, 38, 48], [3, 9, 20], [3, 20, 41], [10, 38, 47], [21, 43], [6, 10, 36, 48], [36, 38, 39], [19, 43], [16], [29, 45], [32], [38, 39], [40], [9, 15, 16, 50], [17], [24, 31], [13, 22, 34], [35, 23, 50]], witnesses: Set<[Int]>([[1, 8, 42, 29, 30, 50], [1, 8, 45, 40, 19, 29, 30, 50], [1, 35, 20, 16, 50], [1, 35, 41, 16, 50]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph8: Run {
        get throws {
            .run("Graph8",
                     configuration: .init(initials: [1], violations: [], graph: [[1, 2], [2, 3], [3, 4], [4]], witnesses: Set<[Int]>([[1, 2, 3, 4]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph9: Run {
        get throws {
            .run("Graph9",
                     configuration: .init(initials: [1], violations: [1], graph: [[1]], witnesses: Set<[Int]>([[1]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph10: Run {
        get throws {
            .run("Graph10",
                     configuration: .init(initials: [], violations: [], graph: [], witnesses: Set<[Int]>([]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph11: Run {
        get throws {
            .run("Graph11",
                     configuration: .init(initials: [], violations: [], graph: [[], [], [], [], [], [], [], [], [], []], witnesses: Set<[Int]>([]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph12: Run {
        get throws {
            .run("Graph12",
                     configuration: .init(initials: [1, 2, 3], violations: [1], graph: [[], [], []], witnesses: Set<[Int]>([[1]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph13: Run {
        get throws {
            .run("Graph13",
                     configuration: .init(initials: [1], violations: [], graph: [[2], [3], []], witnesses: Set<[Int]>([[1, 2, 3]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graphDH: Run {
        get throws {
            .run("GraphDH",
                     configuration: .init(initials: [69], violations: [28, 29, 30, 62, 63, 64, 83, 84, 93, 94], graph: [[1, 15, 35, 49, 70, 86], [2, 16, 36, 50, 70, 86], [3, 17, 37, 51, 70, 86], [4, 18, 38, 52, 70, 86], [5, 15, 39, 49, 71, 88], [6, 16, 40, 50, 71, 88], [7, 17, 41, 51, 71, 88], [8, 15, 42, 49, 73, 90], [9, 16, 43, 50, 73, 90], [10, 17, 44, 51, 73, 90], [11, 15, 45, 49, 75, 92], [12, 16, 46, 50, 75, 92], [13, 17, 47, 51, 75, 92], [14, 18, 48, 52, 75, 92], [1, 15, 35, 49, 70, 86], [2, 16, 36, 50, 70, 86], [3, 17, 37, 51, 70, 86], [4, 18, 38, 52, 70, 86], [1, 19, 35, 53, 72, 87], [2, 20, 36, 54, 72, 87], [4, 21, 38, 55, 72, 87], [1, 22, 35, 56, 74, 89], [3, 23, 37, 57, 74, 89], [4, 24, 38, 58, 74, 89], [1, 25, 35, 59, 76, 91], [3, 26, 37, 60, 76, 91], [4, 27, 38, 61, 76, 91], [1, 28, 35, 62, 78, 93], [2, 29, 36, 63, 78, 93], [4, 30, 38, 64, 78, 93], [1, 31, 35, 65, 80, 95], [2, 32, 36, 66, 80, 95], [3, 33, 37, 67, 80, 95], [4, 34, 38, 68, 80, 95], [1, 31, 35, 65, 80, 95], [2, 32, 36, 66, 80, 95], [3, 33, 37, 67, 80, 95], [4, 34, 38, 68, 80, 95], [5, 31, 39, 65, 82, 97], [6, 32, 40, 66, 82, 97], [7, 33, 41, 67, 82, 97], [8, 31, 42, 65, 84, 99], [9, 32, 43, 66, 84, 99], [10, 33, 44, 67, 84, 99], [11, 31, 45, 65, 85, 101], [12, 32, 46, 66, 85, 101], [13, 33, 47, 67, 85, 101], [14, 34, 48, 68, 85, 101], [11, 15, 45, 49, 75, 92], [12, 16, 46, 50, 75, 92], [13, 17, 47, 51, 75, 92], [14, 18, 48, 52, 75, 92], [11, 19, 45, 53, 77, 94], [12, 20, 46, 54, 77, 94], [14, 21, 48, 55, 77, 94], [11, 22, 45, 56, 79, 96], [13, 23, 47, 57, 79, 96], [14, 24, 48, 58, 79, 96], [11, 25, 45, 59, 81, 98], [13, 26, 47, 60, 81, 98], [14, 27, 48, 61, 81, 98], [11, 28, 45, 62, 83, 100], [12, 29, 46, 63, 83, 100], [14, 30, 48, 64, 83, 100], [11, 31, 45, 65, 85, 101], [12, 32, 46, 66, 85, 101], [13, 33, 47, 67, 85, 101], [14, 34, 48, 68, 85, 101], [1, 15, 35, 49, 70, 86], [1, 15, 35, 49, 70, 86], [5, 15, 39, 49, 71, 88], [6, 16, 40, 50, 71, 88], [8, 15, 42, 49, 73, 90], [10, 17, 44, 51, 73, 90], [11, 15, 45, 49, 75, 92], [14, 18, 48, 52, 75, 92], [11, 19, 45, 53, 77, 94], [14, 21, 48, 55, 77, 94], [11, 22, 45, 56, 79, 96], [14, 24, 48, 58, 79, 96], [11, 25, 45, 59, 81, 98], [13, 26, 47, 60, 81, 98], [11, 28, 45, 62, 83, 100], [12, 29, 46, 63, 83, 100], [11, 31, 45, 65, 85, 101], [1, 15, 35, 49, 70, 86], [1, 19, 35, 53, 72, 87], [2, 20, 36, 54, 72, 87], [1, 22, 35, 56, 74, 89], [3, 23, 37, 57, 74, 89], [1, 25, 35, 59, 76, 91], [4, 27, 38, 61, 76, 91], [1, 28, 35, 62, 78, 93], [4, 30, 38, 64, 78, 93], [1, 31, 35, 65, 80, 95], [4, 34, 38, 68, 80, 95], [5, 31, 39, 65, 82, 97], [7, 33, 41, 67, 82, 97], [8, 31, 42, 65, 84, 99], [9, 32, 43, 66, 84, 99], [11, 31, 45, 65, 85, 101]], witnesses: Set<[Int]>([[69, 35, 31, 80, 24, 74, 10, 73, 42, 84], [69, 35, 31, 80, 24, 74, 44, 84], [69, 35, 31, 80, 24, 74, 73, 42, 84], [69, 35, 31, 80, 58, 24, 74, 44, 84], [69, 35, 31, 80, 58, 79, 22, 74, 44, 84], [69, 35, 31, 80, 58, 79, 22, 74, 73, 42, 84], [69, 35, 31, 80, 79, 22, 74, 44, 84], [69, 35, 65, 11, 92, 61, 98, 7, 88, 54, 94], [69, 35, 80, 24, 74, 44, 84], [69, 35, 80, 24, 74, 73, 42, 84], [69, 35, 80, 58, 79, 22, 74, 44, 84], [69, 35, 80, 79, 22, 74, 44, 84], [69, 49, 11, 92, 61, 98, 7, 88, 54, 94], [69, 49, 45, 31, 80, 24, 74, 44, 84], [69, 49, 92, 38, 80, 24, 74, 44, 84], [69, 49, 92, 61, 98, 7, 88, 54, 94], [69, 49, 92, 61, 98, 41, 7, 88, 54, 94]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var scenarios: [Run] { get throws { try [graph1, graph1a, graph2, graph3, graph4, graph5, graph6, upstream, graph8, graph9, graph10, graph11, graph12, graph13, graphDH] } }
}
