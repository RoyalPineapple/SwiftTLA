// The concrete checker uses sequences for its frontier and predecessor tree.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/TLC/TestGraphs.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum OrderedGraphChecker {
    package enum Null: String, TLAValueType {
        case null
        package static var defaultValue: Self { .null }
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package typealias Current = OneOf<Null,Int>
    package typealias Edge = Pair<Int,Int>
    package struct Configuration {
        @TLADomain(Subsets(of: Int.all)) package let initials: Set<Int>
        @TLADomain(Subsets(of: Int.all)) package let violations: Set<Int>
        @TLADomain(Sequences(of: Subsets(of: Int.all))) package let graph: [Set<Int>]
        @TLADomain(Subsets(of: Sequences(of: Int.all).assuming(Set<[Int]>.self))) package let witnesses: Set<[Int]>
        @TLAName("K") package let workers: Int
    }

    package struct State {
        package var pc: FormalString
        @TLAName("S") package var s: [Int]
        @TLAName("C") package var c: Set<Int> = Set<Int>()
        package var state: Current
        package var successors: Set<Int> = Set<Int>()
        package var i: Int = 1
        package var counterexample: [Int]
        @TLAName("T") package var tree: [Edge]
        @TLAName("L") package var levels: [Int: Int]
    }

    package enum Action: String, CaseIterable, Sendable {
        case scan = "init"
        case finishScan = "initPost"
        case dequeue = "scsr"
        case visit = "each"
        case trace = "trc"
        case stop = "Terminating"
    }
    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "TestGraphs") { (scope: SpecificationScope, config: Configuration.Fields) in
            let initials = config.initials
            let violations = config.violations
            let graph = config.graph
            let witnesses = config.witnesses
            let workers = config.workers
            let machineState = State.initially(in: scope,
                pc: .value(Expr<FormalString>("init")),
                s: .oneOf(Sequences(of:initials,lengths:IntRange(initials.count,through:initials.count)).filter { perm in
                initials.allSatisfy { node in perm.contains(node) }
            }),
                state: .value(Current.first(Null.null.expr)),
                counterexample: .value([Int]()),
                tree: .value([Edge]()),
                levels: .value(Dictionary<Int,Int>()))

            Do(Action.scan,when:machineState.pc == "init") {
                If(machineState.i <= machineState.s.count) {
                    Let(machineState.s[machineState.i]) { node in
                        machineState.state.set(Current.second(node)); machineState.c.insert(node)
                        machineState.levels.set(Dictionary<Int,Int>.mapping(over:machineState.levels.keys.inserting(node)) { k in If(k == node,then:0,else:machineState.levels[k]) })
                        machineState.i += 1
                        If(violations.contains(node)) { machineState.counterexample.set([Int]().appending(node)); machineState.pc.set("trc") }
                    }
                } else: { machineState.pc.set("initPost") }
            }
            Do(Action.finishScan,when:machineState.pc == "initPost") {
                Assert(machineState.c == IntRange(1,through:machineState.s.count).mapping { j in machineState.s[j] })
                machineState.pc.set("scsr")
            }
            Do(Action.dequeue,when:machineState.pc == "scsr") {
                If(machineState.s.isEmpty) { Assert(machineState.s.isEmpty); machineState.pc.set("Done") } else: {
                    With(IntRange(1,through:If(workers <= machineState.s.count,then:workers,else:machineState.s.count))) { index in
                        Let(machineState.s[index]) { node in
                            machineState.state.set(Current.second(node)); machineState.s.set(machineState.s.removing(at:index))
                            machineState.successors.set(graph[node].removing(node).subtracting(machineState.c))
                            If(graph[node].removing(node).isEmpty) { machineState.counterexample.set([Int]().appending(node)); machineState.pc.set("trc") }
                            else: { machineState.pc.set("each") }
                        }
                    }
                }
            }
            Do(Action.visit,when:machineState.pc == "each") {
                If(machineState.successors.isEmpty) { machineState.pc.set("scsr") } else: {
                    With(machineState.successors) { node in
                        let parent = machineState.state.assuming(Int.self)
                        machineState.successors.remove(node); machineState.c.insert(node); machineState.s.append(node)
                        machineState.tree.append(Pair<Int,Int>.literal(parent,node))
                        machineState.levels.set(Dictionary<Int,Int>.mapping(over:machineState.levels.keys.inserting(node)) { k in If(k == node,then:machineState.levels[parent]+1,else:machineState.levels[k]) })
                        If(violations.contains(node)) { machineState.counterexample.set([Int]().appending(parent).appending(node)); machineState.pc.set("trc") }
                    }
                }
            }
            Do(Action.trace,when:machineState.pc == "trc") {
                If(initials.contains(machineState.counterexample.head())) { Assert(!machineState.counterexample.isEmpty); machineState.pc.set("Done") }
                else: {
                    let incoming = machineState.tree.filter { edge in edge.second() == machineState.counterexample.head() }
                    machineState.counterexample.set(machineState.counterexample.prepending(incoming.head().first()))
                }
            }
            Do(Action.stop,when:machineState.pc == "Done") { Skip() }
            WeakFairnessNext()
            Eventually("Termination",machineState.pc == "Done")
            Temporal("Live", .conditional(!violations.isEmpty,then:.eventuallyAlways(witnesses.contains(machineState.counterexample)
                && (workers != 1 || witnesses.allSatisfy { path in machineState.counterexample.count <= path.count })),else:.always(true)))
            let abstract = Instance(of:AbstractGraphChecker.Machine.self) {
                Bind(\.initials,to:initials); Bind(\.violations,to:violations); Bind(\.graph,to:graph)
            }
            let frontier = IntRange(1,through:machineState.s.count).mapping { j in machineState.s[j] }
            let pendingLevel = If(machineState.pc == "init" || machineState.pc == "initPost" || (machineState.pc == "scsr" && machineState.successors.isEmpty && machineState.c == frontier),
                then:0,else:machineState.levels[machineState.state.assuming(Int.self)]+1)
            let pending = machineState.successors.mapping { n in Triple<Int,Int,Int>.literal(pendingLevel,n,machineState.state.assuming(Int.self)) }
            let predecessors = IntRange(1,through:machineState.tree.count).mapping { j in machineState.tree[j] }
                .union(machineState.successors.mapping { n in Pair<Int,Int>.literal(machineState.state.assuming(Int.self),n) })
            Refinement("Refinement", instance:abstract) {
                Map(\.s,projecting:frontier); Map(\.c,from:machineState.c); Map(\.successors,projecting:pending)
                Map(\.done,projecting:!machineState.counterexample.isEmpty); Map(\.tree,projecting:predecessors)
                Map(\.counterexample,from:machineState.counterexample); Map(\.levels,from:machineState.levels)
            }
        }
    }
}

package enum OrderedGraphCheckerChecks {
    package typealias Run = OrderedGraphChecker.Machine.ValidationScenario

    package static var graph1: Run {
        get throws {
            try .run("Graph1",
                     configuration: .init(initials: [1, 2], violations: [4], graph: [[1, 2], [1, 3], [4], [3]], witnesses: Set<[Int]>([[2, 3, 4]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph1a: Run {
        get throws {
            try .run("Graph1a",
                     configuration: .init(initials: [3], violations: [1], graph: [[1, 2], [1, 3], [4], [3]], witnesses: Set<[Int]>([]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Refinement],
                     expectingViolations: [.Live])
        }
    }

    package static var graph2: Run {
        get throws {
            try .run("Graph2",
                     configuration: .init(initials: [1, 3], violations: [2, 5], graph: [[1, 2], [1], [4, 5], [], []], witnesses: Set<[Int]>([[1, 2], [3, 5]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph3: Run {
        get throws {
            try .run("Graph3",
                     configuration: .init(initials: [2], violations: [1], graph: [[1, 2], [2, 3], [3, 4], [1, 4]], witnesses: Set<[Int]>([[2, 3, 4, 1]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph4: Run {
        get throws {
            try .run("Graph4",
                     configuration: .init(initials: [1, 2, 3], violations: [8], graph: [[3], [4], [5], [6], [7], [7], [8, 9], [], [4]], witnesses: Set<[Int]>([[2, 4, 6, 7, 8], [3, 5, 7, 8]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph5: Run {
        get throws {
            try .run("Graph5",
                     configuration: .init(initials: [9], violations: [8], graph: [[4, 2], [3], [4], [5], [6], [7], [8], [9], [2]], witnesses: Set<[Int]>([[9, 2, 3, 4, 5, 6, 7, 8]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph6: Run {
        get throws {
            try .run("Graph6",
                     configuration: .init(initials: [5], violations: [2], graph: [[2, 4, 5], [2], [1], [4], [3]], witnesses: Set<[Int]>([[5, 3, 1, 2]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                     configuration: .init(initials: [1], violations: [50], graph: [[8, 35], [15, 46, 22, 23, 50], [20, 26, 34], [5, 18, 28, 37, 43], [18, 28], [44], [14, 29], [42, 45], [20, 49], [10, 12, 31, 47], [1, 8, 29, 30, 35, 42], [22, 31], [10, 12, 22, 27], [23, 24, 48], [9, 22, 49], [9, 35, 50], [10], [21, 25, 39], [7, 29, 33, 43], [16, 41], [], [4, 36, 39, 47], [7], [12, 22, 23], [5, 6, 39, 44], [3, 35], [10, 13, 17], [6, 25, 33, 32, 43], [23, 30, 40, 45], [23, 50], [24, 38], [19, 33], [6, 7, 14, 38, 48], [3, 9, 20], [3, 20, 41], [10, 38, 47], [21, 43], [6, 10, 36, 48], [36, 38, 39], [19, 43], [16], [29, 45], [32], [38, 39], [40], [9, 15, 16, 50], [17], [24, 31], [13, 22, 34], [35, 23, 50]], witnesses: Set<[Int]>([[1, 8, 42, 29, 30, 50], [1, 8, 45, 40, 19, 29, 30, 50], [1, 35, 20, 16, 50], [1, 35, 41, 16, 50]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph8: Run {
        get throws {
            try .run("Graph8",
                     configuration: .init(initials: [1], violations: [], graph: [[1, 2], [2, 3], [3, 4], [4]], witnesses: Set<[Int]>([[1, 2, 3, 4]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph9: Run {
        get throws {
            try .run("Graph9",
                     configuration: .init(initials: [1], violations: [1], graph: [[1]], witnesses: Set<[Int]>([[1]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph10: Run {
        get throws {
            try .run("Graph10",
                     configuration: .init(initials: [], violations: [], graph: [], witnesses: Set<[Int]>([]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph11: Run {
        get throws {
            try .run("Graph11",
                     configuration: .init(initials: [], violations: [], graph: [[], [], [], [], [], [], [], [], [], []], witnesses: Set<[Int]>([]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph12: Run {
        get throws {
            try .run("Graph12",
                     configuration: .init(initials: [1, 2, 3], violations: [1], graph: [[], [], []], witnesses: Set<[Int]>([[1]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graph13: Run {
        get throws {
            try .run("Graph13",
                     configuration: .init(initials: [1], violations: [], graph: [[2], [3], []], witnesses: Set<[Int]>([[1, 2, 3]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var graphDH: Run {
        get throws {
            try .run("GraphDH",
                     configuration: .init(initials: [69], violations: [28, 29, 30, 62, 63, 64, 83, 84, 93, 94], graph: [[1, 15, 35, 49, 70, 86], [2, 16, 36, 50, 70, 86], [3, 17, 37, 51, 70, 86], [4, 18, 38, 52, 70, 86], [5, 15, 39, 49, 71, 88], [6, 16, 40, 50, 71, 88], [7, 17, 41, 51, 71, 88], [8, 15, 42, 49, 73, 90], [9, 16, 43, 50, 73, 90], [10, 17, 44, 51, 73, 90], [11, 15, 45, 49, 75, 92], [12, 16, 46, 50, 75, 92], [13, 17, 47, 51, 75, 92], [14, 18, 48, 52, 75, 92], [1, 15, 35, 49, 70, 86], [2, 16, 36, 50, 70, 86], [3, 17, 37, 51, 70, 86], [4, 18, 38, 52, 70, 86], [1, 19, 35, 53, 72, 87], [2, 20, 36, 54, 72, 87], [4, 21, 38, 55, 72, 87], [1, 22, 35, 56, 74, 89], [3, 23, 37, 57, 74, 89], [4, 24, 38, 58, 74, 89], [1, 25, 35, 59, 76, 91], [3, 26, 37, 60, 76, 91], [4, 27, 38, 61, 76, 91], [1, 28, 35, 62, 78, 93], [2, 29, 36, 63, 78, 93], [4, 30, 38, 64, 78, 93], [1, 31, 35, 65, 80, 95], [2, 32, 36, 66, 80, 95], [3, 33, 37, 67, 80, 95], [4, 34, 38, 68, 80, 95], [1, 31, 35, 65, 80, 95], [2, 32, 36, 66, 80, 95], [3, 33, 37, 67, 80, 95], [4, 34, 38, 68, 80, 95], [5, 31, 39, 65, 82, 97], [6, 32, 40, 66, 82, 97], [7, 33, 41, 67, 82, 97], [8, 31, 42, 65, 84, 99], [9, 32, 43, 66, 84, 99], [10, 33, 44, 67, 84, 99], [11, 31, 45, 65, 85, 101], [12, 32, 46, 66, 85, 101], [13, 33, 47, 67, 85, 101], [14, 34, 48, 68, 85, 101], [11, 15, 45, 49, 75, 92], [12, 16, 46, 50, 75, 92], [13, 17, 47, 51, 75, 92], [14, 18, 48, 52, 75, 92], [11, 19, 45, 53, 77, 94], [12, 20, 46, 54, 77, 94], [14, 21, 48, 55, 77, 94], [11, 22, 45, 56, 79, 96], [13, 23, 47, 57, 79, 96], [14, 24, 48, 58, 79, 96], [11, 25, 45, 59, 81, 98], [13, 26, 47, 60, 81, 98], [14, 27, 48, 61, 81, 98], [11, 28, 45, 62, 83, 100], [12, 29, 46, 63, 83, 100], [14, 30, 48, 64, 83, 100], [11, 31, 45, 65, 85, 101], [12, 32, 46, 66, 85, 101], [13, 33, 47, 67, 85, 101], [14, 34, 48, 68, 85, 101], [1, 15, 35, 49, 70, 86], [1, 15, 35, 49, 70, 86], [5, 15, 39, 49, 71, 88], [6, 16, 40, 50, 71, 88], [8, 15, 42, 49, 73, 90], [10, 17, 44, 51, 73, 90], [11, 15, 45, 49, 75, 92], [14, 18, 48, 52, 75, 92], [11, 19, 45, 53, 77, 94], [14, 21, 48, 55, 77, 94], [11, 22, 45, 56, 79, 96], [14, 24, 48, 58, 79, 96], [11, 25, 45, 59, 81, 98], [13, 26, 47, 60, 81, 98], [11, 28, 45, 62, 83, 100], [12, 29, 46, 63, 83, 100], [11, 31, 45, 65, 85, 101], [1, 15, 35, 49, 70, 86], [1, 19, 35, 53, 72, 87], [2, 20, 36, 54, 72, 87], [1, 22, 35, 56, 74, 89], [3, 23, 37, 57, 74, 89], [1, 25, 35, 59, 76, 91], [4, 27, 38, 61, 76, 91], [1, 28, 35, 62, 78, 93], [4, 30, 38, 64, 78, 93], [1, 31, 35, 65, 80, 95], [4, 34, 38, 68, 80, 95], [5, 31, 39, 65, 82, 97], [7, 33, 41, 67, 82, 97], [8, 31, 42, 65, 84, 99], [9, 32, 43, 66, 84, 99], [11, 31, 45, 65, 85, 101]], witnesses: Set<[Int]>([[69, 35, 31, 80, 24, 74, 10, 73, 42, 84], [69, 35, 31, 80, 24, 74, 44, 84], [69, 35, 31, 80, 24, 74, 73, 42, 84], [69, 35, 31, 80, 58, 24, 74, 44, 84], [69, 35, 31, 80, 58, 79, 22, 74, 44, 84], [69, 35, 31, 80, 58, 79, 22, 74, 73, 42, 84], [69, 35, 31, 80, 79, 22, 74, 44, 84], [69, 35, 65, 11, 92, 61, 98, 7, 88, 54, 94], [69, 35, 80, 24, 74, 44, 84], [69, 35, 80, 24, 74, 73, 42, 84], [69, 35, 80, 58, 79, 22, 74, 44, 84], [69, 35, 80, 79, 22, 74, 44, 84], [69, 49, 11, 92, 61, 98, 7, 88, 54, 94], [69, 49, 45, 31, 80, 24, 74, 44, 84], [69, 49, 92, 38, 80, 24, 74, 44, 84], [69, 49, 92, 61, 98, 7, 88, 54, 94], [69, 49, 92, 61, 98, 41, 7, 88, 54, 94]]), workers: 1),
                     checking: [.__step_assert_initPost_0, .__step_assert_scsr_0, .__step_assert_trc_0, .Termination, .Live, .Refinement])
        }
    }

    package static var scenarios: [Run] { get throws { try [graph1, graph1a, graph2, graph3, graph4, graph5, graph6, upstream, graph8, graph9, graph10, graph11, graph12, graph13, graphDH] } }
}
