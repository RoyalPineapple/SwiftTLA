// The abstract checker retains a set of pending (level, target, source) observations.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/TLC/TestMCReachability.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum AbstractGraphChecker {
    package typealias Edge = Pair<Int,Int>
    package typealias Pending = Triple<Int,Int,Int>
    package struct State {
        @TLAName("S") package var s: Set<Int>
        @TLAName("C") package var c: Set<Int> = Set<Int>()
        package var successors: Set<Triple<Int, Int, Int>> = Set<Pending>()
        package var done: Bool = false
        @TLAName("T") package var tree: Set<Pair<Int, Int>> = Set<Edge>()
        package var counterexample: [Int] = [Int]()
        @TLAName("L") package var levels: [Int: Int]
    }

    package enum Action: String, CaseIterable, Sendable {
        case initial = "InitCheck"
        case explore = "Explore"
        case each = "Each"
        case trace = "Trc"
        case stop = "Terminating"
    }
    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "TestMCReachability") { (scope: SpecificationScope) in
            let initials = scope.parameter(as: Set<Int>.self, in: Subsets(of: Int.all))
            let violations = scope.parameter(as: Set<Int>.self, in: Subsets(of: Int.all))
            let graph = scope.parameter(as: [Set<Int>].self, in: Sequences(of: Subsets(of: Int.all)))
            let state = State.initially(in: scope,
                s: .value(initials),
                levels: .value(Dictionary<Int,Int>()))
            Do(Action.initial) {
                Guard(!state.done && state.successors.isEmpty)
                With(state.s.subtracting(state.c)) { node in
                    state.c.insert(node)
                    state.levels.set(Dictionary<Int,Int>.mapping(over: state.levels.keys.inserting(node)) { k in If(k == node, then: 0, else: state.levels[k]) })
                    state.done.set(violations.contains(node))
                    If(violations.contains(node)) { state.counterexample.set([Int]().appending(node)) }
                }
            }
            Do(Action.explore) {
                Guard(!state.done && state.successors.isEmpty && state.s.isSubset(of: state.c))
                With(state.s) { node in
                    let neighbors = graph[node].removing(node)
                    let fresh = neighbors.subtracting(state.c)
                    state.s.remove(node)
                    state.successors.set(fresh.mapping { target in Triple<Int,Int,Int>.literal(state.levels[node] + 1, target, node) })
                    state.tree.set(state.tree.union(fresh.mapping { target in Pair<Int,Int>.literal(node,target) }))
                    state.done.set(neighbors.isEmpty)
                    If(neighbors.isEmpty) { state.counterexample.set([Int]().appending(node)) }
                }
            }
            Do(Action.each) {
                Guard(!state.done)
                With(state.successors) { item in
                    let node = item.second()
                    state.successors.remove(item)
                    state.c.insert(node); state.s.insert(node)
                    state.levels.set(Dictionary<Int,Int>.mapping(over: state.levels.keys.inserting(node)) { k in If(k == node, then: item.first(), else: state.levels[k]) })
                    state.done.set(violations.contains(node))
                    If(violations.contains(node)) { state.counterexample.set([Int]().appending(item.third()).appending(node)) }
                }
            }
            Do(Action.trace) {
                Guard(state.done && !state.counterexample.isEmpty && !initials.contains(state.counterexample.head()))
                let parent = Select(from: state.tree) { e in e.second() == state.counterexample.head() }
                state.counterexample.set(state.counterexample.prepending(parent.first()))
            }
            Do(Action.stop, when: state.done) { Skip() }
            WeakFairnessNext()
            Eventually("Termination", state.done || (state.s.isEmpty && state.successors.isEmpty))
            Temporal("Live", .conditional(!violations.isEmpty, then: .eventuallyAlways(!state.counterexample.isEmpty
                && violations.contains(state.counterexample[state.counterexample.count]) && initials.contains(state.counterexample[1])), else: .always(true)))
            // A scenario per published GRAPH value; the default when GRAPH is absent is "7".
        }
    }
}

package enum AbstractGraphCheckerChecks {
    package typealias Run = AbstractGraphChecker.Machine.ValidationScenario

    package static var graph1: Run {
        get throws {
            try .run("Graph1",
                     configuration: .init(initials: [1, 2], violations: [4], graph: [[1, 2], [1, 3], [4], [3]]),
                     checking: [.Termination, .Live])
        }
    }

    package static var graph1a: Run {
        get throws {
            try .run("Graph1a",
                     configuration: .init(initials: [3], violations: [1], graph: [[1, 2], [1, 3], [4], [3]]),
                     checking: [.Termination, .Live])
        }
    }

    package static var graph2: Run {
        get throws {
            try .run("Graph2",
                     configuration: .init(initials: [1, 3], violations: [2, 5], graph: [[1, 2], [1], [4, 5], [], []]),
                     checking: [.Termination, .Live])
        }
    }

    package static var graph3: Run {
        get throws {
            try .run("Graph3",
                     configuration: .init(initials: [2], violations: [1], graph: [[1, 2], [2, 3], [3, 4], [1, 4]]),
                     checking: [.Termination, .Live])
        }
    }

    package static var graph4: Run {
        get throws {
            try .run("Graph4",
                     configuration: .init(initials: [1, 2, 3], violations: [8], graph: [[3], [4], [5], [6], [7], [7], [8, 9], [], [4]]),
                     checking: [.Termination, .Live])
        }
    }

    package static var graph5: Run {
        get throws {
            try .run("Graph5",
                     configuration: .init(initials: [9], violations: [8], graph: [[4, 2], [3], [4], [5], [6], [7], [8], [9], [2]]),
                     checking: [.Termination, .Live])
        }
    }

    package static var graph6: Run {
        get throws {
            try .run("Graph6",
                     configuration: .init(initials: [5], violations: [2], graph: [[2, 4, 5], [2], [1], [4], [3]]),
                     checking: [.Termination, .Live])
        }
    }

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                     configuration: .init(initials: [1], violations: [50], graph: [[8, 35], [15, 46, 22, 23, 50], [20, 26, 34], [5, 18, 28, 37, 43], [18, 28], [44], [14, 29], [42, 45], [20, 49], [10, 12, 31, 47], [1, 8, 29, 30, 35, 42], [22, 31], [10, 12, 22, 27], [23, 24, 48], [9, 22, 49], [9, 35, 50], [10], [21, 25, 39], [7, 29, 33, 43], [16, 41], [], [4, 36, 39, 47], [7], [12, 22, 23], [5, 6, 39, 44], [3, 35], [10, 13, 17], [6, 25, 33, 32, 43], [23, 30, 40, 45], [23, 50], [24, 38], [19, 33], [6, 7, 14, 38, 48], [3, 9, 20], [3, 20, 41], [10, 38, 47], [21, 43], [6, 10, 36, 48], [36, 38, 39], [19, 43], [16], [29, 45], [32], [38, 39], [40], [9, 15, 16, 50], [17], [24, 31], [13, 22, 34], [35, 23, 50]]),
                     checking: [.Termination],
                     expectingViolations: [.Live])
        }
    }

    package static var graph8: Run {
        get throws {
            try .run("Graph8",
                     configuration: .init(initials: [1], violations: [], graph: [[1, 2], [2, 3], [3, 4], [4]]),
                     checking: [.Termination, .Live])
        }
    }

    package static var graph9: Run {
        get throws {
            try .run("Graph9",
                     configuration: .init(initials: [1], violations: [1], graph: [[1]]),
                     checking: [.Termination, .Live])
        }
    }

    package static var graph10: Run {
        get throws {
            try .run("Graph10",
                     configuration: .init(initials: [], violations: [], graph: []),
                     checking: [.Termination, .Live])
        }
    }

    package static var graph11: Run {
        get throws {
            try .run("Graph11",
                     configuration: .init(initials: [], violations: [], graph: [[], [], [], [], [], [], [], [], [], []]),
                     checking: [.Termination, .Live])
        }
    }

    package static var graph12: Run {
        get throws {
            try .run("Graph12",
                     configuration: .init(initials: [1, 2, 3], violations: [1], graph: [[], [], []]),
                     checking: [.Termination, .Live])
        }
    }

    package static var graph13: Run {
        get throws {
            try .run("Graph13",
                     configuration: .init(initials: [1], violations: [], graph: [[2], [3], []]),
                     checking: [.Termination, .Live])
        }
    }

    package static var graphDH: Run {
        get throws {
            try .run("GraphDH",
                     configuration: .init(initials: [69], violations: [28, 29, 30, 62, 63, 64, 83, 84, 93, 94], graph: [[1, 15, 35, 49, 70, 86], [2, 16, 36, 50, 70, 86], [3, 17, 37, 51, 70, 86], [4, 18, 38, 52, 70, 86], [5, 15, 39, 49, 71, 88], [6, 16, 40, 50, 71, 88], [7, 17, 41, 51, 71, 88], [8, 15, 42, 49, 73, 90], [9, 16, 43, 50, 73, 90], [10, 17, 44, 51, 73, 90], [11, 15, 45, 49, 75, 92], [12, 16, 46, 50, 75, 92], [13, 17, 47, 51, 75, 92], [14, 18, 48, 52, 75, 92], [1, 15, 35, 49, 70, 86], [2, 16, 36, 50, 70, 86], [3, 17, 37, 51, 70, 86], [4, 18, 38, 52, 70, 86], [1, 19, 35, 53, 72, 87], [2, 20, 36, 54, 72, 87], [4, 21, 38, 55, 72, 87], [1, 22, 35, 56, 74, 89], [3, 23, 37, 57, 74, 89], [4, 24, 38, 58, 74, 89], [1, 25, 35, 59, 76, 91], [3, 26, 37, 60, 76, 91], [4, 27, 38, 61, 76, 91], [1, 28, 35, 62, 78, 93], [2, 29, 36, 63, 78, 93], [4, 30, 38, 64, 78, 93], [1, 31, 35, 65, 80, 95], [2, 32, 36, 66, 80, 95], [3, 33, 37, 67, 80, 95], [4, 34, 38, 68, 80, 95], [1, 31, 35, 65, 80, 95], [2, 32, 36, 66, 80, 95], [3, 33, 37, 67, 80, 95], [4, 34, 38, 68, 80, 95], [5, 31, 39, 65, 82, 97], [6, 32, 40, 66, 82, 97], [7, 33, 41, 67, 82, 97], [8, 31, 42, 65, 84, 99], [9, 32, 43, 66, 84, 99], [10, 33, 44, 67, 84, 99], [11, 31, 45, 65, 85, 101], [12, 32, 46, 66, 85, 101], [13, 33, 47, 67, 85, 101], [14, 34, 48, 68, 85, 101], [11, 15, 45, 49, 75, 92], [12, 16, 46, 50, 75, 92], [13, 17, 47, 51, 75, 92], [14, 18, 48, 52, 75, 92], [11, 19, 45, 53, 77, 94], [12, 20, 46, 54, 77, 94], [14, 21, 48, 55, 77, 94], [11, 22, 45, 56, 79, 96], [13, 23, 47, 57, 79, 96], [14, 24, 48, 58, 79, 96], [11, 25, 45, 59, 81, 98], [13, 26, 47, 60, 81, 98], [14, 27, 48, 61, 81, 98], [11, 28, 45, 62, 83, 100], [12, 29, 46, 63, 83, 100], [14, 30, 48, 64, 83, 100], [11, 31, 45, 65, 85, 101], [12, 32, 46, 66, 85, 101], [13, 33, 47, 67, 85, 101], [14, 34, 48, 68, 85, 101], [1, 15, 35, 49, 70, 86], [1, 15, 35, 49, 70, 86], [5, 15, 39, 49, 71, 88], [6, 16, 40, 50, 71, 88], [8, 15, 42, 49, 73, 90], [10, 17, 44, 51, 73, 90], [11, 15, 45, 49, 75, 92], [14, 18, 48, 52, 75, 92], [11, 19, 45, 53, 77, 94], [14, 21, 48, 55, 77, 94], [11, 22, 45, 56, 79, 96], [14, 24, 48, 58, 79, 96], [11, 25, 45, 59, 81, 98], [13, 26, 47, 60, 81, 98], [11, 28, 45, 62, 83, 100], [12, 29, 46, 63, 83, 100], [11, 31, 45, 65, 85, 101], [1, 15, 35, 49, 70, 86], [1, 19, 35, 53, 72, 87], [2, 20, 36, 54, 72, 87], [1, 22, 35, 56, 74, 89], [3, 23, 37, 57, 74, 89], [1, 25, 35, 59, 76, 91], [4, 27, 38, 61, 76, 91], [1, 28, 35, 62, 78, 93], [4, 30, 38, 64, 78, 93], [1, 31, 35, 65, 80, 95], [4, 34, 38, 68, 80, 95], [5, 31, 39, 65, 82, 97], [7, 33, 41, 67, 82, 97], [8, 31, 42, 65, 84, 99], [9, 32, 43, 66, 84, 99], [11, 31, 45, 65, 85, 101]]),
                     checking: [.Termination, .Live])
        }
    }

    package static var scenarios: [Run] { get throws { try [graph1, graph1a, graph2, graph3, graph4, graph5, graph6, upstream, graph8, graph9, graph10, graph11, graph12, graph13, graphDH] } }
}
