import Foundation
import Testing
import SwiftTLA
@testable import SwiftTLAEngineModels
@testable import SwiftTLANativeCompiler

/// What a breadth-first search leaves behind, in the model's numbering: states and edge positions from one.
private struct SearchResult: Equatable {
    var level: [Int]
    var parent: [Int]
    var parentEdge: [Int]
    var queue: [Int]
    var trace: [Int]
    var traceEdges: [Int]
}

/// Breadth-first search in plain Swift, with states numbered from zero. It stops when it discovers the goal.
private func plainSearch(_ graph: NumberedGraph, goal: Int?) -> SearchResult {
    let count = graph.successors.count
    var firstEdge = [0]
    for targets in graph.successors { firstEdge.append(firstEdge[firstEdge.count - 1] + targets.count) }
    var level = [Int](repeating: 0, count: count)
    var parent = [Int?](repeating: nil, count: count)
    var parentEdge = [Int?](repeating: nil, count: count)
    var order: [Int] = []
    for state in graph.initial where level[state] == 0 {
        level[state] = 1
        order.append(state)
    }
    var found = goal.map { level[$0] > 0 } ?? false
    var next = 0
    search: while !found, next < order.count {
        let source = order[next]
        next += 1
        for (position, target) in graph.successors[source].enumerated() where level[target] == 0 {
            level[target] = level[source] + 1
            parent[target] = source
            parentEdge[target] = firstEdge[source] + position
            order.append(target)
            if target == goal {
                found = true
                break search
            }
        }
    }
    // Walk back from the goal, then read the walk from its initial state: each entry with the edge into it.
    var walk: [(state: Int, edge: Int?)] = []
    var walker = found ? goal : nil
    while let state = walker {
        walk.append((state, parentEdge[state]))
        walker = parent[state]
    }
    walk.reverse()
    return .init(level: level, parent: parent.map { ($0 ?? -1) + 1 }, parentEdge: parentEdge.map { ($0 ?? -1) + 1 },
                 queue: order.map { $0 + 1 }, trace: walk.map { $0.state + 1 }, traceEdges: walk.map { ($0.edge ?? -1) + 1 })
}

/// The fewest edges from an initial state to each state, by relaxing every edge once for each state.
/// Nil for a state no initial state reaches.
private func fewestEdges(_ graph: NumberedGraph) -> [Int?] {
    var distance = [Int?](repeating: nil, count: graph.successors.count)
    for state in graph.initial { distance[state] = 0 }
    for _ in graph.successors.indices {
        for (source, targets) in graph.successors.enumerated() {
            guard let here = distance[source] else { continue }
            for target in targets where distance[target].map({ $0 > here + 1 }) ?? true { distance[target] = here + 1 }
        }
    }
    return distance
}

/// Runs the generated machine to its end.
private func generatedSearch(_ graph: NumberedGraph, goal: Int?) throws -> SearchResult {
    var machine = try ShortestTraceSearch.Machine.makeMachine(configuration: graph.configuration(goal: goal))
    let bound = machine.configuration.stepBound
    let steps = try machine.runToCompletion(maximumSteps: bound)
    #expect(steps < bound)
    #expect(try machine.enabledActions() == [.Terminating])
    let state = machine.state
    #expect(state.found == (goal.map { state.level[$0] > 0 } ?? false))
    return .init(level: state.level, parent: state.parent, parentEdge: state.parentEdge,
                 queue: state.queue, trace: state.trace, traceEdges: state.traceEdges)
}

/// Every goal to search for in a graph: none, then each state.
private func goals(_ graph: NumberedGraph) -> [Int?] { [nil] + graph.successors.indices.map { $0 } }

private func scenario(_ graph: NumberedGraph, goal: Int?) -> ShortestTraceSearch.Machine.ValidationScenario {
    .run("search", configuration: graph.configuration(goal: goal),
         checking: Set(ShortestTraceSearch.Machine.Property.allCases))
}

/// What a checked run found: nil when it exhausted the graph with no violation and the run always ends.
private func violation(_ graph: NumberedGraph, goal: Int?) throws -> String? {
    let report = try scenario(graph, goal: goal).checkReport(maximumStates: 512)
    guard case .exhausted(let reached) = report.outcome else { return report.description }
    return reached.temporalResults[.terminates]?.status == .satisfied ? nil : "the run does not always end"
}

/// Graphs of four states checked by `checksSampledFourStateGraphs`, out of 2^20 with their sets of initial states.
private let sampledFourStateGraphs = 1_000

private let fixedGraphs: [NumberedGraph] = [
    .init(successors: [], initial: []),
    .init(successors: [[]], initial: []),
    .init(successors: [[0]], initial: [0, 0]),
    // A chain, and the same chain entered in the middle.
    .init(successors: [[1], [2], [3], []], initial: [0]),
    .init(successors: [[1], [2], [3], []], initial: [2]),
    // A cycle with a tail that nothing reaches.
    .init(successors: [[1], [2], [0], [0]], initial: [1]),
    // Two ways of the same length to state 3: the edge read first wins.
    .init(successors: [[1, 2], [3], [3], []], initial: [0]),
    // A long way and a short way to state 4, listed long way first.
    .init(successors: [[1, 4], [2], [3], [4], []], initial: [0]),
    // Repeated edges, edges to the source itself, and two initial states out of order.
    .init(successors: [[0, 0, 1, 1], [1, 3, 3], [0], [2, 2]], initial: [3, 1, 3]),
    // The nearer initial state is listed second.
    .init(successors: [[1], [2], [3], [], [3]], initial: [0, 4])
]

/// The generated breadth-first search agrees with plain Swift, and every reachable state of the model
/// keeps its invariants on every small graph.
struct ShortestTraceSearchModelTests {
    @Test("a run to completion leaves the levels, found-from states, order and trace plain Swift computes, on fixed graphs")
    func searchesFixedGraphs() throws {
        for graph in fixedGraphs {
            for goal in goals(graph) {
                #expect(try generatedSearch(graph, goal: goal) == plainSearch(graph, goal: goal),
                        "\(graph), goal \(String(describing: goal))")
            }
        }
        // The short way wins although the long way is read first. The trace runs from the initial state to
        // the goal, with the edge into each entry.
        let shortcut = try generatedSearch(fixedGraphs[7], goal: 4)
        #expect(shortcut.trace == [1, 5])
        #expect(shortcut.traceEdges == [0, 2])
        #expect(shortcut.parentEdge[4] == 2)
    }

    @Test("a run to completion leaves what plain Swift computes, on seeded random graphs")
    func searchesSeededRandomGraphs() throws {
        var generator = SeededGenerator(state: 0x5EED_B0F5)
        func graph(states: Int, edges: Int, initial: Int) -> NumberedGraph {
            var successors = [[Int]](repeating: [], count: states)
            guard states > 0 else { return .init(successors: successors, initial: []) }
            for _ in 0..<edges {
                successors[Int.random(in: 0..<states, using: &generator)].append(Int.random(in: 0..<states, using: &generator))
            }
            return .init(successors: successors,
                         initial: (0..<initial).map { _ in Int.random(in: 0..<states, using: &generator) })
        }
        // Sparse graphs leave states unreached; dense ones repeat edges.
        for _ in 0..<200 {
            let states = Int.random(in: 0...40, using: &generator)
            let random = graph(states: states, edges: Int.random(in: 0...(states * 3), using: &generator),
                               initial: Int.random(in: 0...3, using: &generator))
            let goal = states > 0 && Bool.random(using: &generator) ? Int.random(in: 0..<states, using: &generator) : nil
            #expect(try generatedSearch(random, goal: goal) == plainSearch(random, goal: goal),
                    "\(random), goal \(String(describing: goal))")
        }
        // One graph far larger than any checked graph.
        let large = graph(states: 2_000, edges: 5_000, initial: 2)
        #expect(try generatedSearch(large, goal: nil) == plainSearch(large, goal: nil))
        #expect(try generatedSearch(large, goal: 1_999) == plainSearch(large, goal: 1_999))
    }

    @Test("on every graph of up to three states the levels are the fewest edges from an initial state",
          arguments: 0...3)
    func levelsAreFewestEdges(count: Int) throws {
        for graph in NumberedGraph.all(count: count) {
            let distance = fewestEdges(graph)
            let whole = try generatedSearch(graph, goal: nil)
            #expect(whole.level == distance.map { $0.map { $0 + 1 } ?? 0 }, "\(graph)")
            #expect(whole == plainSearch(graph, goal: nil), "\(graph)")
            for goal in graph.successors.indices {
                let result = try generatedSearch(graph, goal: goal)
                // The trace holds one state more than the fewest edges to the goal, or nothing.
                #expect(result.trace.count == distance[goal].map { $0 + 1 } ?? 0, "\(graph), goal \(goal)")
                #expect(result == plainSearch(graph, goal: goal), "\(graph), goal \(goal)")
            }
        }
    }

    @Test("a check of every graph of up to three states, every set of initial states and every goal finds no violation and every run ends",
          arguments: 0...3)
    func checksEverySmallGraph(count: Int) throws {
        let graphs = NumberedGraph.all(count: count)
        // Each pair of states has an edge or not, and each state is initial or not.
        #expect(graphs.count == 1 << (count * count + count))
        for graph in graphs {
            for goal in goals(graph) {
                let defect = try violation(graph, goal: goal)
                #expect(defect == nil, "\(graph), goal \(String(describing: goal))")
            }
        }
    }

    @Test("a check of a seeded sample of graphs of four states, each with every goal, finds no violation and every run ends")
    func checksSampledFourStateGraphs() throws {
        var generator = SeededGenerator(state: 0xF0_0125)
        for _ in 0..<sampledFourStateGraphs {
            let graph = NumberedGraph(count: 4, edges: Int.random(in: 0..<(1 << 16), using: &generator),
                                      initial: Int.random(in: 1..<(1 << 4), using: &generator))
            for goal in goals(graph) {
                let defect = try violation(graph, goal: goal)
                #expect(defect == nil, "\(graph), goal \(String(describing: goal))")
            }
        }
    }

    @Test("a check finds no violation on graphs with repeated edges and repeated initial states")
    func checksFixedGraphs() throws {
        for graph in fixedGraphs {
            for goal in goals(graph) {
                let defect = try violation(graph, goal: goal)
                #expect(defect == nil, "\(graph), goal \(String(describing: goal))")
            }
        }
    }

    @Test("a check rejects a graph whose edge leads to a state that does not exist")
    func rejectsMalformedGraphs() throws {
        let configuration = ShortestTraceSearch.Configuration(
            stateCount: 1, offsets: [0, 1], targets: [2], initial: [1], goal: 0)
        let malformed = ShortestTraceSearch.Machine.ValidationScenario.run(
            "malformed", configuration: configuration, checking: Set(ShortestTraceSearch.Machine.Property.allCases))
        #expect(throws: ExplorationError.assumptionViolated) { try malformed.checkReport(maximumStates: 64) }
    }

    @Test("the search can run to completion, and each step that writes an array writes it in place")
    func reportsExecution() throws {
        let source = packageRoot().appendingPathComponent("Sources/SwiftTLAEngineModels/ShortestTraceSearch.swift")
        let program = try CompiledModel(contentsOf: source, declarationNamed: "ShortestTraceSearch").program
        let report = SwiftNativeCompiler.executionReport(
            for: try MacroCompilation(program: program, surface: GeneratedSurface(typeName: "ShortestTraceSearch")))
        #expect(report.runToCompletion == .available)
        // startTrace makes the two trace arrays anew; the steps that write one element write it in place.
        let inPlace: Set = ["admitState", "discover", "extendTrace"]
        for action in report.actions {
            // The compiler adds the action that ends the algorithm.
            guard action.name != "Terminating" else { continue }
            let expected: MachineExecutionReport.StepPath = inPlace.contains(action.name)
                ? .inPlace : .straightLine(commitsInPlace: true)
            #expect(action.path == expected, "\(action.name)")
        }
        #expect(Set(report.actions.map(\.name)) == Set(ShortestTraceSearch.Action.allCases.map(\.rawValue)))
    }

    @Test("the exported TLA+ writes the level and the found-from state of a discovered state with EXCEPT")
    func exportsElementWrites() throws {
        let source = packageRoot().appendingPathComponent("Sources/SwiftTLAEngineModels/ShortestTraceSearch.swift")
        let rendered = try CompiledModel(contentsOf: source, declarationNamed: "ShortestTraceSearch")
            .render(validation: scenario(fixedGraphs[7], goal: 4))
        let bundle = try rendered.tlaBundle(checking: rendered.checkNames, checkDeadlock: true)
        let module = bundle.files.map(\.tla).joined(separator: "\n")
        #expect(module.contains("[level EXCEPT ![candidate] = (level[current] + 1)]"))
        #expect(module.contains("[parent EXCEPT ![candidate] = current]"))
        #expect(module.contains("[level EXCEPT ![candidate] = 1]"))
        #expect(module.contains("[trace EXCEPT ![level[walker]] = walker]"))
    }

    @Test("a check catches a search that gives a discovered state the level of the state it was found from")
    func catchesALevelThatIsNotIncremented() throws {
        typealias Machine = LevelKeepingTraceSearch.Machine
        // State 2 is found from state 1 and wrongly stays at level one.
        let graph = NumberedGraph(successors: [[1], []], initial: [0])
        let search = graph.configuration(goal: 1)
        let defective = Machine.ValidationScenario.run("levelKept",
            configuration: .init(stateCount: search.stateCount, offsets: search.offsets, targets: search.targets,
                                 initial: search.initial, goal: search.goal),
            checking: [.levelIsOneMoreThanTheLevelOfTheStateFoundFrom, .finishedTraceReachesAnInitialState])
        let report = try defective.checkReport(maximumStates: 64)
        guard case .counterexample(let witness) = report.outcome else {
            Issue.record("the defect was not found:\n\(report)")
            return
        }
        #expect(witness.violations == [.invariant(.levelIsOneMoreThanTheLevelOfTheStateFoundFrom)])
        #expect(witness.trace.last?.state.state.level == [1, 1])

        // The same graph passes the check of the model.
        #expect(try violation(graph, goal: 1) == nil)
    }
}
