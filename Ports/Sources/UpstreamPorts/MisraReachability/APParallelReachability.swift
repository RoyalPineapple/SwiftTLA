// Workers mark a shared frontier and publish one successor at a time.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/MisraReachability/APParReach.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "APParReach")
package struct APParallelReachabilityModel {
    package enum Location: String, CaseIterable {
        case claim = "a"
        case mark = "b"
        case publish = "c"
        case done = "Done"
    }

    @TLAName("Nodes") package let nodes: Set<String>
    @TLAName("Procs") package let workers: Set<String>
    @TLAName("Root") package let root: String
    @TLAName("Succ") @TLADomain(keys: \Self.nodes, values: Subsets(of: String.all))
    package let successors: [String: Set<String>]

    private(set) package var marked: Set<String> = []
    @TLAName("vroot") private(set) package var frontier: Set<String>
    @TLAName("u") private(set) package var current: [String: String]
    @TLAName("toVroot") private(set) package var pending: [String: Set<String>]
    @TLAName("pc") private(set) package var locations: [String: Location]

    init(nodes: Set<String>, workers: Set<String>, root: String, successors: [String: Set<String>]) {
        self.nodes = nodes
        self.workers = workers
        self.root = root
        self.successors = successors
        frontier = Set([root])
        current = Dictionary(uniqueKeysWithValues: workers.map { worker in (worker, root) })
        pending = Dictionary(uniqueKeysWithValues: workers.map { worker in (worker, Set<String>()) })
        locations = Dictionary(uniqueKeysWithValues: workers.map { worker in (worker, Location.claim) })
    }

    var allFinished: Bool { workers.allSatisfy { worker in locations[worker]! == .done } }

    @Assumption var validPopulation: Bool { nodes.contains(root) && !workers.isEmpty }
    @Assumption var validSuccessors: Bool { nodes.allSatisfy { node in successors[node]!.isSubset(of: nodes) } }

    @TLAName("a") @Action mutating func claimFrontierNode(@In(\Self.workers) process: String) throws {
        try require(locations[process]! == .claim)
        if frontier.isEmpty {
            locations[process] = .done
        } else {
            // Choosing a node leaves it on the frontier, so another worker can pick the same node.
            let node = try oneOf(frontier)
            current[process] = node
            locations[process] = .mark
        }
    }

    @TLAName("b") @Action mutating func markOrRemoveNode(@In(\Self.workers) process: String) throws {
        try require(locations[process]! == .mark)
        let node = current[process]!
        if marked.contains(node) {
            frontier.remove(node)
            locations[process] = .claim
        } else {
            marked.insert(node)
            pending[process] = successors[node]!
            locations[process] = .publish
        }
    }

    @TLAName("c") @Action mutating func publishNextSuccessor(@In(\Self.workers) process: String) throws {
        try require(locations[process]! == .publish)
        let outstanding = pending[process]!
        if outstanding.isEmpty {
            locations[process] = .claim
        } else {
            let node = try oneOf(outstanding)
            frontier.insert(node)
            pending[process] = outstanding.subtracting(Set([node]))
        }
    }

    @TLAName("Terminating") @Action mutating func terminated() throws {
        try require(allFinished)
    }

    @Fairness func progress(@In(\Self.workers) worker: String) -> FairnessRule<Action> {
        .weak(anyOf: [.claimFrontierNode(process: worker), .markOrRemoveNode(process: worker), .publishNextSuccessor(process: worker)])
    }

    @TLAName("Inv") @Invariant var invariant: Bool {
        marked.isSubset(of: nodes) && frontier.isSubset(of: nodes)
            && Dictionary.all(from: workers, to: nodes).contains(current) && Set(pending.keys) == workers
            && workers.allSatisfy { worker in
                pending[worker]!.isSubset(of: nodes)
                    && (locations[worker]! == .publish || pending[worker]!.isEmpty)
                    && (locations[worker]! != .mark || frontier.union(marked).contains(current[worker]!))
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
            return try [
                check("APParReach", .init(nodes: nodes, workers: ["p1_OF_PROC", "p2_OF_PROC"], root: "n1_OF_NODE", successors: neighbors)),
                check("DirectedPath", .init(nodes: ["start", "end"], workers: ["worker"], root: "start",
                                            successors: ["start": ["end"], "end": []]))
            ]
        }
    }
}
