import Dispatch
import PortRegistry
import Foundation
import Testing
import UpstreamPorts
@testable import SwiftTLA
@testable import SwiftTLACompiler

private var profileRequested: Bool {
    ProcessInfo.processInfo.environment["SWIFTTLA_NATIVE_GRAPH_PHASE_BENCHMARK"] == "1"
}

struct NativeGraphPhaseBenchmarkTests {
    @Test("Published EWD840 graph storage and query costs", .enabled(if: profileRequested))
    func ewd840GraphPhases() throws {
        typealias Machine = EWD840Model.Machine
        let scenario = EWD840Checks.ewd840.request
        let starts = try scenario.initialMachines()
        let source = try #require(starts.first)
        let scopes = try scenario.fairnessConditions(on: source)
        try #require(starts.count == 192)
        try #require(scopes.count == 1 && scopes.first?.isStrong == false)
        try #require(scenario.checking.properties.contains(.TDSpec))
        let property = try #require(try source.temporalProperties(checking: [.Liveness])[.Liveness])
        let (graph, explorationNS) = try measured {
            try ReachabilityGraph(initialMachines: starts, maximumStates: 1_000,
                checking: .init(properties: [], checkDeadlock: false), behavior: scenario.behavior,
                fairness: scopes, search: scenario.search(starts, maximumStates: 1_000))
        }
        try #require(graph.searchIdentity == .fullSnapshot && graph.stateCount == 302)
        let snapshots = graph.states
        let initialStates = graph.initialStates
        let initialIDs = snapshots.indices.filter { initialStates.contains(snapshots[$0]) }
        try #require(initialIDs.count == 192)
        let goal = try #require(snapshots.last)
        try #require(!initialStates.contains(goal))
        let indexed = property.map { predicate -> @Sendable (Int, Int) throws -> Bool in
            { source, target in try predicate(snapshots[source], snapshots[target]) }
        }

        let integerStride = MemoryLayout<Int>.stride
        let labels = graph.edgeCount * MemoryLayout<Machine.Action>.stride
        let offsetsAndTargets = (graph.stateCount + 1 + graph.edgeCount) * integerStride
        let tracePredecessors = 2 * graph.stateCount * integerStride
        print("native-graph-input case=ewd840-0 states=\(graph.stateCount) edges=\(graph.edgeCount)"
            + " starts=\(initialIDs.count) explorationNS=\(explorationNS)")
        print("native-graph-inline-payload labelBytes=\(labels) offsetsAndTargetsBytes=\(offsetsAndTargets)"
            + " tracePredecessorBytes=\(tracePredecessors)")

        for sample in 1...3 {
            let (path, traceNS) = try measured { try graph.trace(to: goal) }
            try #require(path.count > 1 && path.last?.state == goal)
            let first = try #require(path.first)
            try #require(first.action == nil && initialStates.contains(first.state))
            for (before, after) in zip(path, path.dropFirst()) {
                let action = try #require(after.action)
                var found = false
                graph.forEachEdge { source, label, target in
                    if source == before.state && label == action && target == after.state { found = true }
                }
                try #require(found)
            }

            var fairnessGraph = graph
            let (checker, preparationNS) = try measured { try fairnessGraph.temporalChecker() }
            let (analysis, fairnessNS) = try measured {
                try checker.analyze(indexed, initialStates: initialIDs, renderScope: { scopes[$0].name })
            }
            try #require(analysis.status == .satisfied)
            try #require(Set(analysis.enabledActions.keys) == Set(scopes.map(\.name)))

            // Start the generated query with the original graph so preparation
            // inside a refinement cannot reuse the previous sample's checker.
            var refinementGraph = graph
            let (failures, refinementNS) = try measured {
                try source.refinementFailures(in: &refinementGraph, checking: [.TDSpec])
            }
            try #require(failures.isEmpty)
            print("native-graph-phase sample=\(sample) traceSteps=\(path.count - 1) traceNS=\(traceNS)"
                + " fairnessPreparationNS=\(preparationNS) fairnessAnalysisNS=\(fairnessNS)"
                + " fairComponents=\(analysis.fairComponents.count) rejectedComponents=\(analysis.rejectedComponents.count)"
                + " generatedRefinementNS=\(refinementNS)")
        }
    }

    private func measured<Result>(_ operation: () throws -> Result) rethrows -> (Result, UInt64) {
        let start = DispatchTime.now().uptimeNanoseconds
        let result = try operation()
        return (result, DispatchTime.now().uptimeNanoseconds - start)
    }
}
