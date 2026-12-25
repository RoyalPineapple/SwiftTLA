import Foundation
@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

/// The reached flags of a search with no goal, as the module closure and the lowerer run it.
private func reached(_ successors: [[Int]], seeds: [Int]) throws -> [Bool] {
    let configuration = ShortestTraceSearch.Configuration(successors: successors, initial: seeds)
    var machine = try ShortestTraceSearch.Machine.makeMachine(configuration: configuration)
    let steps = try machine.runToCompletion(maximumSteps: configuration.stepBound)
    #expect(steps < configuration.stepBound, "\(successors), seeds \(seeds)")
    #expect(try machine.enabledActions() == [.Terminating])
    #expect(try ShortestTraceSearch.run(configuration) == machine.state)
    return machine.state.level.map { $0 > 0 }
}

/// What a checked run with no goal found: nil when it exhausted the graph with no violation and the run
/// always ends.
private func violation(_ successors: [[Int]], seeds: [Int]) throws -> String? {
    let report = try CheckRequest<ShortestTraceSearch.Machine>(
        "reachable", configuration: .init(successors: successors, initial: seeds),
        checking: Set(ShortestTraceSearch.Machine.Property.allCases)).checkReport(maximumStates: 4_096)
    guard case .exhausted(let reached) = report.outcome else { return report.description }
    return reached.temporalResults[.terminates]?.status == .satisfied ? nil : "the run does not always end"
}

/// Every set of seeds on `count` nodes, in increasing order.
private func seedSets(count: Int) -> [[Int]] {
    (0..<(1 << count)).map { chosen in (0..<count).filter { chosen & (1 << $0) != 0 }.map { $0 + 1 } }
}

struct ReachableSetTests {
    @Test("a search with no goal reaches the least closed set that contains the seeds, on every graph of up to three nodes and every set of seeds",
          arguments: 0...3)
    func reachesTheClosureOnEverySmallGraph(count: Int) throws {
        for graph in NumberedDependencies.all(count: count) {
            for seeds in seedSets(count: count) {
                #expect(try reached(graph, seeds: seeds) == leastClosedSet(graph, seeds: seeds), "\(graph), seeds \(seeds)")
            }
        }
    }

    @Test("reached sets equal the least closed set on seeded random graphs, with repeated seeds and edges")
    func reachesTheClosureOnRandomGraphs() throws {
        #expect(try reached([[2, 2], [], [1]], seeds: [3, 3]) == [true, true, true])
        var generator = SeededGenerator(state: 0xC105_EDAB)
        for round in 0..<300 {
            let count = Int.random(in: 0...40, using: &generator)
            let graph = NumberedDependencies.random(count: count, density: Int.random(in: 0...3, using: &generator),
                                                    acyclic: round % 4 == 0, using: &generator)
            let seeds = count == 0 ? [] : (0..<Int.random(in: 0...3, using: &generator)).map { _ in
                Int.random(in: 1...count, using: &generator)
            }
            #expect(try reached(graph, seeds: seeds) == leastClosedSet(graph, seeds: seeds), "\(graph), seeds \(seeds)")
        }
    }

    @Test("a check with no goal, of every graph of up to three nodes and every set of seeds, finds no violation and every run ends",
          arguments: 0...3)
    func checksEverySmallGraph(count: Int) throws {
        for graph in NumberedDependencies.all(count: count) {
            for seeds in seedSets(count: count) {
                let defect = try violation(graph, seeds: seeds)
                #expect(defect == nil, "\(graph), seeds \(seeds): \(defect ?? "")")
            }
        }
        #expect(try violation([[2, 2], [], [1]], seeds: [3, 3, 1]) == nil)
    }
}
