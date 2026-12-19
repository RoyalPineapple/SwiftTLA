// Workers mark a shared frontier and publish one successor at a time.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/MisraReachability/APParReach.tla
import SwiftTLA
import SwiftTLAMacros

@TLAName("APParReach") @TLAModel
package struct APParallelReachabilityModel {
    @TLAName("Nodes") package let nodes: Set<String>
    @TLAName("Procs") package let workers: Set<String>
    @TLAName("Root") package let root: String
    @TLAName("Succ")
    package let successors: [String: Set<String>]

    private(set) package var marked: Set<String> = []
    @TLAName("vroot") private(set) package var frontier: Set<String>
    @TLAName("u") private(set) package var current: [String: String]
    @TLAName("toVroot") private(set) package var pending: [String: Set<String>]

    init(nodes: Set<String>, workers: Set<String>, root: String, successors: [String: Set<String>]) {
        self.nodes = nodes
        self.workers = workers
        self.root = root
        self.successors = successors
        frontier = Set([root])
        current = Dictionary(uniqueKeysWithValues: workers.map { worker in (worker, root) })
        pending = Dictionary(uniqueKeysWithValues: workers.map { worker in (worker, Set<String>()) })
    }

    var allFinished: Bool { workers.allSatisfy { worker in position[worker] == .finished } }

    @Assumption var validPopulation: Bool { nodes.contains(root) && !workers.isEmpty }
    @Assumption var validSuccessors: Bool {
        Set(successors.keys) == nodes && nodes.allSatisfy { node in successors[node]!.isSubset(of: nodes) }
    }

    @Fair @TLAName("p") @Process
    private static func p(@In(\Self.workers) id: String) async throws {
        while try await claimFrontierNode(id) {
            if try await markOrRemoveNode(id) {
                try await publishNextSuccessor(id)
            }
        }
    }

    /// Claims a frontier node, or finds the frontier empty and finishes.
    @TLAName("a") @Step private mutating func claimFrontierNode(_ id: String) throws -> Bool {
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
    @TLAName("b") @Step private mutating func markOrRemoveNode(_ id: String) -> Bool {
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

    @TLAName("c") @Step private mutating func publishNextSuccessor(_ id: String) throws -> Progress<Void> {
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
            && Set(current.keys) == workers && workers.allSatisfy { worker in nodes.contains(current[worker]!) } && Set(pending.keys) == workers
            && workers.allSatisfy { worker in
                pending[worker]!.isSubset(of: nodes)
                    && (position[worker] == .publishNextSuccessor || pending[worker]!.isEmpty)
                    && (position[worker] != .markOrRemoveNode || frontier.union(marked).contains(current[worker]!))
            }
    }
}

package enum APParallelReachabilityChecks {
    package typealias Run = APParallelReachabilityModel.Machine.ValidationScenario

    private static func check(_ name: String, _ configuration: APParallelReachabilityModel.Configuration) -> Run {
        .run(name, configuration: configuration, checking: [.Inv], behavior: .initialAndNext)
    }

    package static var scenarios: [Run] {
        get throws {
            let nodes: Set<String> = ["n1_OF_NODE", "n2_OF_NODE", "n3_OF_NODE"]
            let neighbors = Dictionary(uniqueKeysWithValues: nodes.map { ($0, nodes.subtracting([$0])) })
            return [
                check("APParReach", .init(nodes: nodes, workers: ["p1_OF_PROC", "p2_OF_PROC"], root: "n1_OF_NODE", successors: neighbors)),
                check("DirectedPath", .init(nodes: ["start", "end"], workers: ["worker"], root: "start",
                                            successors: ["start": ["end"], "end": []]))
            ]
        }
    }
}
