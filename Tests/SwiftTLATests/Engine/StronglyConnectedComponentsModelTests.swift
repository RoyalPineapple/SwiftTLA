import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

/// The components the liveness checker gets, in the order they finished. States are numbered from one, as in the
/// model's fixtures.
private func generatedComponents(_ successors: [[Int]]) throws -> [Set<Int>] {
    let components = try NumberedGraph(successors: successors.map { $0.map { NodeID($0 - 1) } })
        .stronglyConnectedComponents()
    for number in 0..<components.count {
        #expect(components.members(of: number).allSatisfy { components.component(of: $0) == number }, "\(successors)")
    }
    return (0..<components.count).map { number in Set(components.members(of: number).map { $0.index + 1 }) }
}

/// What a checked run found: nil when it exhausted the graph with no violation and the run always ends.
private func violation(_ successors: [[Int]]) throws -> String? {
    let report = try StronglyConnectedComponents.Machine.ValidationScenario.run(
        "components", configuration: .init(successors: successors),
        checking: Set(StronglyConnectedComponents.Machine.Property.allCases)).checkReport(maximumStates: 4_096)
    guard case .exhausted(let reached) = report.outcome else { return report.description }
    return reached.temporalResults[.terminates]?.status == .satisfied ? nil : "the run does not always end"
}

/// The components are the classes of mutual reachability, and every edge between two of them leads to
/// one listed earlier.
private func isReverseTopologicalPartition(_ components: [Set<Int>], of successors: [[Int]]) -> Bool {
    guard Set(components) == mutualReachabilityClasses(successors), components.count == Set(components).count else {
        return false
    }
    let position = Dictionary(uniqueKeysWithValues: components.enumerated().flatMap { index, members in
        members.map { ($0, index) }
    })
    return successors.enumerated().allSatisfy { source, targets in
        targets.allSatisfy { position[$0]! <= position[source + 1]! }
    }
}

/// The generated strongly connected components the liveness checker runs are the ones the hand-written
/// Tarjan search found, in the same order, and the model keeps its invariants on every small graph.
struct StronglyConnectedComponentsModelTests {
    @Test("a run finds the components the hand-written search found, in its order, on every graph of up to four states",
          arguments: 0...4)
    func agreesOnEverySmallGraph(count: Int) throws {
        for graph in NumberedDependencies.all(count: count) {
            let components = try generatedComponents(graph)
            #expect(components == handWrittenComponents(graph), "\(graph)")
            #expect(isReverseTopologicalPartition(components, of: graph), "\(graph)")
        }
    }

    @Test("edges read in another order change the order of the components as they changed it for the hand-written search")
    func followsTheEdgeOrder() throws {
        for graph in NumberedDependencies.all(count: 3) {
            let reversed = graph.map { Array($0.reversed()) }
            #expect(try generatedComponents(reversed) == handWrittenComponents(reversed), "\(reversed)")
        }
        // From 1, the search reads 3 first, so {3} finishes before {2}; read the other way round, {2} does.
        #expect(try generatedComponents([[3, 2], [], []]) == [[3], [2], [1]])
        #expect(try generatedComponents([[2, 3], [], []]) == [[2], [3], [1]])
    }

    @Test("components agree with the hand-written search on seeded random graphs with repeated edges and self-loops")
    func agreesOnRandomGraphs() throws {
        var generator = SeededGenerator(state: 0x5CC0_7A21)
        for _ in 0..<400 {
            let count = Int.random(in: 1...60, using: &generator)
            let graph = LivenessGraphs.random(count: count, density: Int.random(in: 0...4, using: &generator),
                                              using: &generator)
            let components = try generatedComponents(graph)
            #expect(components == handWrittenComponents(graph), "\(graph)")
            #expect(isReverseTopologicalPartition(components, of: graph), "\(graph)")
        }
        // One long cycle, and a long chain: the search path is as deep as the graph.
        let cycle = (1...2_000).map { [$0 % 2_000 + 1] }
        #expect(try generatedComponents(cycle) == [Set(1...2_000)])
        let chain = (1...2_000).map { $0 == 2_000 ? [] : [$0 + 1] }
        #expect(try generatedComponents(chain) == (1...2_000).reversed().map { [$0] })
    }

    @Test("a run ends before its step limit, with nothing left to do, on every graph of up to three states", arguments: 0...3)
    func endsWithinTheStepLimit(count: Int) throws {
        for graph in NumberedDependencies.all(count: count) {
            var machine = try StronglyConnectedComponents.Machine.makeMachine(configuration: .init(successors: graph))
            let bound = machine.configuration.stepBound
            #expect(try machine.runToCompletion(maximumSteps: bound) < bound, "\(graph)")
            #expect(try machine.enabledActions() == [.Terminating], "\(graph)")
        }
    }

    @Test("a check of every graph of up to three states finds no violation and every run ends", arguments: 0...3)
    func checksEverySmallGraph(count: Int) throws {
        for graph in NumberedDependencies.all(count: count) {
            let defect = try violation(graph)
            #expect(defect == nil, "\(graph): \(defect ?? "")")
        }
    }

    @Test("a check of graphs with repeated edges and edges in decreasing order finds no violation")
    func checksRepeatedAndReorderedEdges() throws {
        for graph in [[[2, 2, 1], [1, 3, 2], [3, 1]], [[4, 3, 2], [1], [4, 2], [3, 3]], [[2], [3], [4], [1, 1]]] {
            let defect = try violation(graph)
            #expect(defect == nil, "\(graph): \(defect ?? "")")
        }
    }

    @Test("a check rejects an edge that names no state, and offsets that do not cover the edges")
    func rejectsMalformedGraphs() throws {
        for configuration in [StronglyConnectedComponents.Configuration(count: 1, offsets: [0, 1], targets: [2]),
                              StronglyConnectedComponents.Configuration(count: 1, offsets: [0, 0], targets: [1])] {
            let scenario = StronglyConnectedComponents.Machine.ValidationScenario.run(
                "malformed", configuration: configuration,
                checking: Set(StronglyConnectedComponents.Machine.Property.allCases))
            #expect(throws: ExplorationError.assumptionViolated) { try scenario.checkReport(maximumStates: 64) }
        }
    }
}
