// A work list discovers all nodes reachable from the starting node.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/MisraReachability/Reachable.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "MCReachable")
package struct ReachableModel {
    package enum Node: CaseIterable {
        case n1, n2, n3, n4
    }

    package enum Location: String, CaseIterable {
        case explore = "a"
        case done = "Done"
    }

    @TLAName("Nodes") package let nodes: Set<Node>
    @TLAName("Root") package let start: Node

    private(set) package var marked: Set<Node> = []
    @TLAName("vroot") private(set) package var frontier: Set<Node>
    @TLAName("pc") private(set) package var location: Location = .explore

    init(nodes: Set<Node>, start: Node) {
        self.nodes = nodes
        self.start = start
        frontier = Set([start])
    }

    @Assumption var validRoot: Bool { nodes.contains(start) }

    var root: Set<Node> { Set([start]) }
    var successors: [Node: Set<Node>] {
        choose(from: Dictionary.all(from: nodes, to: Set.all(subsetsOf: nodes).filter { $0.count == 2 })) { _ in true }
    }

    static func followsEdges(_ path: [Node], in graph: [Node: Set<Node>]) -> Bool {
        (1..<path.count).allSatisfy { index in graph[path[index - 1]]!.contains(path[index]) }
    }

    static func reachableFrom(_ starts: Set<Node>, in graph: [Node: Set<Node>], nodes: Set<Node>) -> Set<Node> {
        let paths = Array.all(of: nodes, counts: 1...nodes.count)
        return nodes.filter { end in
            paths.contains { path in
                starts.contains(path[0]) && path[path.count - 1] == end && Self.followsEdges(path, in: graph)
            }
        }
    }

    @TLAName("a") @Action mutating func processFrontierOrFinish() throws {
        try require(location == .explore)
        if frontier.isEmpty {
            location = .done
        } else {
            let node = try oneOf(frontier)
            if marked.contains(node) {
                frontier.remove(node)
            } else {
                marked.insert(node)
                frontier.formUnion(successors[node]!)
            }
        }
    }

    @TLAName("Terminating") @Action mutating func terminating() throws {
        try require(location == .done)
    }

    @Fairness var progress: FairnessRule<Action> { .weak(anyOf: [.processFrontierOrFinish, .terminating]) }

    var discovered: Set<Node> { marked.union(frontier) }
    var reachable: Set<Node> { Self.reachableFrom(root, in: successors, nodes: nodes) }
    var remaining: Set<Node> { Self.reachableFrom(frontier, in: successors, nodes: nodes) }
    var wellTyped: Bool {
        marked.isSubset(of: nodes) && frontier.isSubset(of: nodes) && (location != .done || frontier.isEmpty)
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool { wellTyped }
    @TLAName("Inv1") @Invariant var markedSuccessors: Bool {
        wellTyped && marked.allSatisfy { node in successors[node]!.isSubset(of: discovered) }
    }
    @TLAName("Inv2") @Invariant var discoveredReachability: Bool {
        marked.union(remaining) == Self.reachableFrom(discovered, in: successors, nodes: nodes)
    }
    @TLAName("Inv3") @Invariant var rootReachability: Bool { reachable == marked.union(remaining) }
    @TLAName("PartialCorrectness") @Invariant var partialCorrectness: Bool { location != .done || marked == reachable }
    @TLAName("Termination") @Temporal var termination: TemporalProperty { .eventually(location == .done) }
}

package enum ReachableChecks {
    package typealias Run = ReachableModel.Machine.ValidationScenario

    package static let upstream = Run.run("Upstream",
        configuration: .init(nodes: [.n1, .n2, .n3, .n4], start: .n1),
        checking: [.TypeOK, .Inv1, .Inv2, .Inv3, .PartialCorrectness, .Termination])

    package static let twoNodes = Run.run("TwoNodes",
        configuration: .init(nodes: [.n2, .n3], start: .n2),
        checking: [.TypeOK, .Inv1, .Inv2, .Inv3, .PartialCorrectness, .Termination])
}
