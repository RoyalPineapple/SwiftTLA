// Workers mark a shared frontier and publish one successor at a time.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/MisraReachability/APParReach.tla
import SwiftTLA
import SwiftTLAMacros

@TLAName("APParReach") @TLAModel
package struct APParallelReachabilityModel {
    /// A graph node: upstream's Apalache strings, and the port's two-node check.
    package enum Node: String, CaseIterable, Sendable {
        case n1 = "n1_OF_NODE", n2 = "n2_OF_NODE", n3 = "n3_OF_NODE"
        case start, end
    }
    /// A worker: upstream's Apalache strings, and the port's one-worker check.
    package enum Worker: String, CaseIterable, Sendable {
        case p1 = "p1_OF_PROC", p2 = "p2_OF_PROC"
        case worker
    }

    @TLAName("Nodes") package let nodes: Set<Node>
    @TLAName("Procs") package let workers: Set<Worker>
    @TLAName("Root") package let root: Node
    @TLAName("Succ")
    package let successors: TotalMap<Node, Set<Node>>

    private(set) package var marked: Set<Node> = []
    @TLAName("vroot") private(set) package var frontier: Set<Node>
    @TLAName("u") private(set) package var current: TotalMap<Worker, Node>
    @TLAName("toVroot") private(set) package var pending: TotalMap<Worker, Set<Node>>

    init(nodes: Set<Node>, workers: Set<Worker>, root: Node, successors: TotalMap<Node, Set<Node>>) {
        self.nodes = nodes
        self.workers = workers
        self.root = root
        self.successors = successors
        frontier = Set([root])
        current = TotalMap(keys: workers, repeating: root)
        pending = TotalMap(keys: workers, repeating: Set<Node>())
    }

    @Assumption var validPopulation: Bool { nodes.contains(root) && !workers.isEmpty }
    @Assumption var validSuccessors: Bool {
        Set(successors.keys) == nodes && successors.values.allSatisfy { $0.isSubset(of: nodes) }
    }

    @TLAName("p") @Process
    private static func p(@In(\Self.workers) id: Worker) async throws {
        while try await claimFrontierNode(id) {
            if try await markOrRemoveNode(id) {
                try await publishNextSuccessor(id)
            }
        }
    }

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

    @TLAName("b") @Step private mutating func markOrRemoveNode(_ id: Worker) -> Bool {
        let node = current[id]
        if marked.contains(node) {
            frontier.remove(node)
            return false
        } else {
            marked.insert(node)
            pending[id] = successors[node]
            return true
        }
    }

    @TLAName("c") @Step private mutating func publishNextSuccessor(_ id: Worker) throws -> Progress<Void> {
        let outstanding = pending[id]
        if outstanding.isEmpty {
            return .completed()
        } else {
            let node = try #oneOf(outstanding)
            frontier.insert(node)
            pending[id].remove(node)
            return .pending
        }
    }

    @TLAName("Inv") @Invariant var invariant: Bool {
        marked.isSubset(of: nodes) && frontier.isSubset(of: nodes)
            && Set(current.keys) == workers && Set(pending.keys) == workers
            && workers.allSatisfy { worker in
                nodes.contains(current[worker]) && pending[worker].isSubset(of: nodes)
                    && (position[worker] == .publishNextSuccessor || pending[worker].isEmpty)
                    && (position[worker] != .markOrRemoveNode || frontier.contains(current[worker]) || marked.contains(current[worker]))
            }
    }
}
