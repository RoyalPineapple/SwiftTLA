// Each node can shorten its route to the root through a neighbor.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpanningTree/APSpanTree.tla

import SwiftTLA
import SwiftTLAMacros

@Fair
@TLAName("APSpanTree") @TLAModel
package struct APSpanTreeModel {
    /// A graph node: upstream's Apalache strings, and the port's two-node check.
    package enum Node: String, CaseIterable, Sendable {
        case n1 = "n1_OF_NODE", n2 = "n2_OF_NODE", n3 = "n3_OF_NODE"
        case east, west
    }

    @TLAName("Nodes") package let nodes: Set<Node>
    @TLAName("Root") package let root: Node
    @TLAName("MaxCardinality") package let maxCardinality: Int
    @TLAName("Edges") package let edges: Set<Set<Node>>

    @TLAName("mom") private(set) package var parent: TotalMap<Node, Node>
    @TLAName("dist") private(set) package var distanceFromRoot: TotalMap<Node, Int>

    init(nodes: Set<Node>, root: Node, maxCardinality: Int, edges: Set<Set<Node>>) {
        self.nodes = nodes
        self.root = root
        self.maxCardinality = maxCardinality
        self.edges = edges
        parent = TotalMap(keys: nodes) { $0 }
        distanceFromRoot = TotalMap(keys: nodes) { node in node == root ? 0 : maxCardinality }
    }

    @Assumption var validRootAndBound: Bool { nodes.contains(root) && maxCardinality >= nodes.count }
    @Assumption var validEdges: Bool { edges.allSatisfy { edge in edge.isSubset(of: nodes) && edge.count == 2 } }

    @TLAName("Next") @Action mutating func relax() throws {
        let node = try #oneOf(nodes)
        let neighbor = try #oneOf(nodes)
        try #when(edges.contains(Set([node, neighbor])))

        let current = distanceFromRoot[node]
        let viaNeighbor = distanceFromRoot[neighbor]
        try #when(viaNeighbor < current - 1)
        let distance = try #oneOf((viaNeighbor + 1)..<current)
        distanceFromRoot[node] = distance
        parent[node] = neighbor
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(parent.keys) == nodes && parent.values.allSatisfy { nodes.contains($0) }
            && Set(distanceFromRoot.keys) == nodes && distanceFromRoot.values.allSatisfy { $0 >= 0 }
    }
}
