// Each node can shorten its route to the root through a neighbor.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpanningTree/APSpanTree.tla

import SwiftTLA
import SwiftTLAMacros

@Fair
@TLAName("APSpanTree") @TLAModel
package struct APSpanTreeModel {
    @TLAName("Nodes") package let nodes: Set<String>
    @TLAName("Root") package let root: String
    @TLAName("MaxCardinality") package let maxCardinality: Int
    @TLAName("Edges") package let edges: Set<Set<String>>

    @TLAName("mom") private(set) package var parent: TotalMap<String, String>
    @TLAName("dist") private(set) package var distanceFromRoot: TotalMap<String, Int>

    init(nodes: Set<String>, root: String, maxCardinality: Int, edges: Set<Set<String>>) {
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
