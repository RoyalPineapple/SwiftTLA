import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct DiscoveryLevelTests {
    @Test("generated checking and application calls share transitions and snapshots")
    func sharesGeneratedTransitions() throws {
        let machine = try ConvergingFrontiers.Machine.makeMachine(.init(node: 1))
        let application = try machine.successors()
        var checking: [(action: ConvergingFrontiers.Action, machine: ConvergingFrontiers.Machine)] = []
        try machine.visitOutcomes(for: nil) { outcome in
            if case .step(let step) = outcome {
                checking.append((step.action, step.successor))
            }
            return true
        }
        var streamed: [(action: ConvergingFrontiers.Action, snapshot: ConvergingFrontiers.Machine.Snapshot)] = []
        let found = try machine.visitSuccessors { action, successor in
            streamed.append((action, successor.snapshot))
            return true
        }
        #expect(found)
        // Each call iterates its own Swift sets, whose order is per instance, so the calls agree as collections.
        func transitions(_ pairs: [(ConvergingFrontiers.Action, ConvergingFrontiers.Machine.Snapshot)]) -> [String] {
            pairs.map { "\($0.0) -> \($0.1)" }.sorted()
        }
        let checked = transitions(checking.map { ($0.action, $0.machine.snapshot) })
        #expect(transitions(application.map { ($0.action, $0.machine.snapshot) }) == checked)
        #expect(transitions(streamed.map { ($0.action, $0.snapshot) }) == checked)
        var stoppedAfter: [ConvergingFrontiers.Machine.Snapshot] = []
        let stoppedWithSuccessor = try machine.visitSuccessors { _, successor in
            stoppedAfter.append(successor.snapshot)
            return false
        }
        #expect(stoppedWithSuccessor)
        #expect(checking.count > 1)
        #expect(stoppedAfter.count == 1 && checking.contains { $0.machine.snapshot == stoppedAfter[0] })
        #expect(machine.snapshot == (try ConvergingFrontiers.Machine.makeMachine(.init(node: 1))).snapshot)
    }

    @Test("The handwritten invariant checks the discovery level, including the shorter path to the join")
    func checksArrivalLevels() throws {
        let initial = DiscoveryLevelProbe(machine: try ConvergingFrontiers.Machine.makeMachine(.init(node: 1)))
        for _ in 0..<2 {
            let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 130,
                checking: .init(properties: Set(DiscoveryLevelProbe.invariantProperties), checkDeadlock: false))
            #expect(graph.dependsOnLevel)
            #expect(graph.transitions.count == 130)
            #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 130)
        }
        print("Semantic probe · handwritten-level-read · traversal-dependent")
    }
}
