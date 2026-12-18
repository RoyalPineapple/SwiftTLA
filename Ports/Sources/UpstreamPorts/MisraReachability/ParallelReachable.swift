// Workers share a frontier. Unpublished discoveries belong to the sequential frontier until transferred.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/MisraReachability/ParReach.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "MCParReach")
package struct ParallelReachableModel {
    package enum Node: CaseIterable {
        case n1, n2, n3, n4
    }

    package enum Worker: CaseIterable {
        case p1, p2
    }

    package enum Location: String, CaseIterable {
        case claim = "a"
        case mark = "b"
        case publish = "c"
        case done = "Done"
    }

    @TLAName("Nodes") package let nodes: Set<Node>
    @TLAName("Root") package let start: Node
    @TLAName("Procs") package let workers: Set<Worker>

    private(set) package var marked: Set<Node> = []
    @TLAName("vroot") private(set) package var frontier: Set<Node>
    @TLAName("u") private(set) package var current: [Worker: Node]
    @TLAName("toVroot") private(set) package var pending: [Worker: Set<Node>]
    @TLAName("pc") private(set) package var locations: [Worker: Location]

    init(nodes: Set<Node>, start: Node, workers: Set<Worker>) {
        self.nodes = nodes
        self.start = start
        self.workers = workers
        frontier = Set([start])
        current = Dictionary(uniqueKeysWithValues: workers.map { worker in (worker, start) })
        pending = Dictionary(uniqueKeysWithValues: workers.map { worker in (worker, Set<Node>()) })
        locations = Dictionary(uniqueKeysWithValues: workers.map { worker in (worker, Location.claim) })
    }

    var successors: [Node: Set<Node>] {
        choose(from: Dictionary.all(from: nodes, to: Set.all(subsetsOf: nodes).filter { $0.count == 2 })) { _ in true }
    }

    var allFinished: Bool { workers.allSatisfy { worker in locations[worker]! == .done } }

    @Assumption var validPopulation: Bool { nodes.contains(start) && !workers.isEmpty }

    @TLAName("a") @Action mutating func claimFrontierNode(@In(\Self.workers) process: Worker) throws {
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

    @TLAName("b") @Action mutating func markOrRemoveNode(@In(\Self.workers) process: Worker) throws {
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

    @TLAName("c") @Action mutating func publishNextSuccessor(@In(\Self.workers) process: Worker) throws {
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

    @Fairness func progress(@In(\Self.workers) worker: Worker) -> FairnessRule<Action> {
        .weak(anyOf: [.claimFrontierNode(process: worker), .markOrRemoveNode(process: worker), .publishNextSuccessor(process: worker)])
    }

    @TLAName("Inv") @Invariant var invariant: Bool {
        marked.isSubset(of: nodes) && frontier.isSubset(of: nodes)
            && Set(current.keys) == workers && Set(pending.keys) == workers
            && workers.allSatisfy { worker in
                nodes.contains(current[worker]!) && pending[worker]!.isSubset(of: nodes)
                    && (locations[worker]! == .publish || pending[worker]!.isEmpty)
                    && (locations[worker]! != .mark || frontier.union(marked).contains(current[worker]!))
            }
    }

    var sequentialFrontier: Set<Node> { frontier.union(Set(workers.flatMap { pending[$0]! })) }
    var sequentialLocation: Location { allFinished ? .done : .claim }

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
