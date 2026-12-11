import Foundation
@testable import SwiftTLA
import Testing

/// Runs the committed machine the compiler runs to its end. Returns the reached flags and the steps.
private func generatedClosure(_ successors: [[Int]], seeds: [Int]) throws -> (reached: [Bool], steps: Int) {
    var machine = try ReachableClosure.Machine.makeMachine(configuration: .init(successors: successors, seeds: seeds))
    let bound = machine.configuration.stepBound
    let steps = try machine.runToCompletion(maximumSteps: bound)
    #expect(steps < bound, "\(successors), seeds \(seeds)")
    #expect(try machine.enabledActions() == [.Terminating])
    return (machine.state.reached, steps)
}

/// The recursive local operators as the compiler now finds them: each operator whose closure from its
/// own references contains it.
private func generatedRecursiveOperators(_ successors: [[Int]]) throws -> Set<Int> {
    try Set(successors.indices.filter { index in
        try generatedClosure(successors, seeds: successors[index]).reached[index]
    }.map { $0 + 1 })
}

/// What a checked run found: nil when it exhausted the graph with no violation and the run always ends.
private func violation(_ successors: [[Int]], seeds: [Int]) throws -> String? {
    let report = try ReachableClosure.Machine.ValidationScenario.run(
        "closure", configuration: .init(successors: successors, seeds: seeds),
        checking: Set(ReachableClosure.Machine.Property.allCases)).checkReport(maximumStates: 4_096)
    guard case .exhausted(let reached) = report.outcome else { return report.description }
    return reached.temporalResults[.terminates]?.status == .satisfied ? nil : "the run does not always end"
}

/// Every set of seeds on `count` nodes, in increasing order.
private func seedSets(count: Int) -> [[Int]] {
    (0..<(1 << count)).map { chosen in (0..<count).filter { chosen & (1 << $0) != 0 }.map { $0 + 1 } }
}

/// The generated closure the compiler runs is the least closed set that contains the seeds, finds the
/// recursive operators the hand-written search found, and keeps its invariants on every small graph.
struct ReachableClosureModelTests {
    @Test("a run reaches the least closed set that contains the seeds, on every graph of up to three nodes and every set of seeds",
          arguments: 0...3)
    func closesEverySmallGraph(count: Int) throws {
        for graph in NumberedDependencies.all(count: count) {
            for seeds in seedSets(count: count) {
                #expect(try generatedClosure(graph, seeds: seeds).reached == leastClosedSet(graph, seeds: seeds),
                        "\(graph), seeds \(seeds)")
            }
        }
    }

    @Test("the recursive operators are the ones the hand-written search found, on every graph of up to four nodes",
          arguments: 0...4)
    func findsRecursiveOperatorsOnEverySmallGraph(count: Int) throws {
        for graph in NumberedDependencies.all(count: count) {
            #expect(try generatedRecursiveOperators(graph) == handWrittenRecursiveOperators(graph), "\(graph)")
        }
    }

    @Test("closures and recursive operators agree with plain Swift on seeded random graphs, with repeated seeds and edges")
    func closesRandomGraphs() throws {
        // A repeated seed and a repeated edge are read once each.
        #expect(try generatedClosure([[2, 2], [], [1]], seeds: [3, 3]).reached == [true, true, true])
        var generator = SeededGenerator(state: 0xC105_EDAB)
        for round in 0..<300 {
            let count = Int.random(in: 0...40, using: &generator)
            let graph = NumberedDependencies.random(count: count, density: Int.random(in: 0...3, using: &generator),
                                                    acyclic: round % 4 == 0, using: &generator)
            let seeds = count == 0 ? [] : (0..<Int.random(in: 0...3, using: &generator)).map { _ in
                Int.random(in: 1...count, using: &generator)
            }
            #expect(try generatedClosure(graph, seeds: seeds).reached == leastClosedSet(graph, seeds: seeds),
                    "\(graph), seeds \(seeds)")
            #expect(try generatedRecursiveOperators(graph) == handWrittenRecursiveOperators(graph), "\(graph)")
        }
    }

    @Test("a check of every graph of up to three nodes and every set of seeds finds no violation and every run ends",
          arguments: 0...3)
    func checksEverySmallGraph(count: Int) throws {
        for graph in NumberedDependencies.all(count: count) {
            for seeds in seedSets(count: count) {
                let defect = try violation(graph, seeds: seeds)
                #expect(defect == nil, "\(graph), seeds \(seeds): \(defect ?? "")")
            }
        }
    }

    @Test("a check rejects an edge or a seed that names no node")
    func rejectsMalformedGraphs() throws {
        for configuration in [ReachableClosure.Configuration(count: 1, offsets: [0, 1], targets: [2], seeds: [1]),
                              ReachableClosure.Configuration(count: 1, offsets: [0, 0], targets: [], seeds: [0])] {
            let scenario = ReachableClosure.Machine.ValidationScenario.run(
                "malformed", configuration: configuration, checking: Set(ReachableClosure.Machine.Property.allCases))
            #expect(throws: ExplorationError.assumptionViolated) { try scenario.checkReport(maximumStates: 64) }
        }
    }
}
