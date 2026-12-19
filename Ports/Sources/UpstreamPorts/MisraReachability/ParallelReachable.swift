// Workers share a frontier. Unpublished discoveries belong to the sequential frontier until transferred.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/MisraReachability/ParReach.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("MCParReach") @TLAModel
package struct ParallelReachableModel {
    package enum Node: CaseIterable {
        case n1, n2, n3, n4
    }

    package enum Worker: CaseIterable {
        case p1, p2
    }

    @TLAName("Nodes") package let nodes: Set<Node>
    @TLAName("Root") package let start: Node
    @TLAName("Procs") package let workers: Set<Worker>

    private(set) package var marked: Set<Node> = []
    @TLAName("vroot") private(set) package var frontier: Set<Node>
    @TLAName("u") private(set) package var current: [Worker: Node]
    @TLAName("toVroot") private(set) package var pending: [Worker: Set<Node>]

    init(nodes: Set<Node>, start: Node, workers: Set<Worker>) {
        self.nodes = nodes
        self.start = start
        self.workers = workers
        frontier = Set([start])
        current = Dictionary(uniqueKeysWithValues: workers.map { worker in (worker, start) })
        pending = Dictionary(uniqueKeysWithValues: workers.map { worker in (worker, Set<Node>()) })
    }

    var successors: [Node: Set<Node>] { Self.leastSuccessors(nodes) }

    /// `CHOOSE succ \in [Nodes -> {2-node sets}] : TRUE` picks the least function. The candidates share one domain,
    /// so the least function holds the least 2-node set at each node: the two least nodes.
    static func leastSuccessors(_ nodes: Set<Node>) -> [Node: Set<Node>] {
        let first = #choose(from: nodes) { _ in true }
        let pair = Set([first, #choose(from: nodes.subtracting(Set([first]))) { _ in true }])
        return Dictionary(uniqueKeysWithValues: nodes.map { node in (node, pair) })
    }

    var allFinished: Bool { workers.allSatisfy { worker in position[worker] == .finished } }

    @Assumption var validPopulation: Bool { nodes.contains(start) && !workers.isEmpty }

    @Fair @TLAName("p") @Process
    private static func p(@In(\Self.workers) id: Worker) async throws {
        while try await claimFrontierNode(id) {
            if try await markOrRemoveNode(id) {
                try await publishNextSuccessor(id)
            }
        }
    }

    /// Claims a frontier node, or finds the frontier empty and finishes.
    @TLAName("a") @Step private mutating func claimFrontierNode(_ id: Worker) throws -> Bool {
        if frontier.isEmpty {
            return false
        } else {
            // Choosing a node leaves it on the frontier, so another worker can pick the same node.
            let node = try #oneOf(frontier)
            current[id] = node
            return true
        }
    }

    /// Marks the claimed node and goes on to publish its successors, or removes a marked node and claims again.
    @TLAName("b") @Step private mutating func markOrRemoveNode(_ id: Worker) -> Bool {
        let node = current[id]!
        if marked.contains(node) {
            frontier.remove(node)
            return false
        } else {
            marked.insert(node)
            pending[id] = successors[node]!
            return true
        }
    }

    @TLAName("c") @Step private mutating func publishNextSuccessor(_ id: Worker) throws -> Progress<Void> {
        let outstanding = pending[id]!
        if outstanding.isEmpty {
            return .completed()
        } else {
            let node = try #oneOf(outstanding)
            frontier.insert(node)
            pending[id] = outstanding.subtracting(Set([node]))
            return .pending
        }
    }

    @TLAName("Inv") @Invariant var invariant: Bool {
        marked.isSubset(of: nodes) && frontier.isSubset(of: nodes)
            && Set(current.keys) == workers && Set(pending.keys) == workers
            && workers.allSatisfy { worker in
                nodes.contains(current[worker]!) && pending[worker]!.isSubset(of: nodes)
                    && (position[worker] == .publishNextSuccessor || pending[worker]!.isEmpty)
                    && (position[worker] != .markOrRemoveNode || frontier.union(marked).contains(current[worker]!))
            }
    }

    var sequentialFrontier: Set<Node> { frontier.union(Set(workers.flatMap { pending[$0]! })) }
    /// Reachable's `pc`: "Done" once every worker has finished, "a" before.
    var sequentialLocation: String { allFinished ? "Done" : "a" }

    @TLAName("Refines") @Refinement var sequential: (configuration: ReachableModel.Configuration, state: ReachableModel.State) {
        (configuration: .init(nodes: SwiftTLA.formalProjection(nodes), start: SwiftTLA.formalProjection(start)),
         state: .init(marked: SwiftTLA.formalProjection(marked), frontier: SwiftTLA.formalProjection(sequentialFrontier),
                      location: SwiftTLA.formalProjection(sequentialLocation)))
    }
}

package enum ParallelReachableChecks {
    package typealias Run = ParallelReachableModel.Machine.ValidationScenario

    package static let upstream = Run.run("Upstream",
        configuration: .init(nodes: [.n1, .n2, .n3, .n4], start: .n1, workers: [.p1, .p2]),
        checking: [.Inv, .Refines])

    package static let twoNodes = Run.run("TwoNodes",
        configuration: .init(nodes: [.n2, .n3], start: .n2, workers: [.p2]),
        checking: [.Inv, .Refines])
}
