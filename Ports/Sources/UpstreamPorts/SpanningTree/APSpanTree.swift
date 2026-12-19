// Nodes update their parent and distance toward a root in the Apalache version of the spanning-
// tree exercise.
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

    @TLAName("mom") private(set) package var parent: [String: String]
    @TLAName("dist") private(set) package var distanceFromRoot: [String: Int]

    init(nodes: Set<String>, root: String, maxCardinality: Int, edges: Set<Set<String>>) {
        self.nodes = nodes
        self.root = root
        self.maxCardinality = maxCardinality
        self.edges = edges
        parent = Dictionary(uniqueKeysWithValues: nodes.map { node in (node, node) })
        distanceFromRoot = Dictionary(uniqueKeysWithValues: nodes.map { node in (node, node == root ? 0 : maxCardinality) })
    }

    @Assumption var validRootAndBound: Bool { nodes.contains(root) && maxCardinality >= nodes.count }
    @Assumption var validEdges: Bool { edges.allSatisfy { edge in edge.isSubset(of: nodes) && edge.count == 2 } }

    @TLAName("Next") @Action mutating func relax() throws {
        let node = try #oneOf(nodes)
        let neighbor = try #oneOf(nodes)
        try #when(edges.contains(Set([node, neighbor])) && distanceFromRoot[neighbor]! < 1 + distanceFromRoot[node]!)
        // `lower..upper` is empty in TLA+ when lower > upper; a Swift range would stop the process there.
        let lower = distanceFromRoot[neighbor]! + 1
        let upper = distanceFromRoot[node]! - 1
        try #when(lower <= upper)
        let distance = try #oneOf(lower...upper)
        distanceFromRoot[node] = distance
        parent[node] = neighbor
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(parent.keys) == nodes && nodes.allSatisfy { node in nodes.contains(parent[node]!) }
            && Set(distanceFromRoot.keys) == nodes && nodes.allSatisfy { node in distanceFromRoot[node]! >= 0 }
    }
}

package enum APSpanTreeChecks {
    package typealias Run = APSpanTreeModel.Machine.ValidationScenario

    package static let upstream = Run.run("Upstream",
        configuration: .init(nodes: ["n1_OF_NODE", "n2_OF_NODE", "n3_OF_NODE"], root: "n1_OF_NODE",
                             maxCardinality: 3, edges: [["n1_OF_NODE", "n2_OF_NODE"], ["n2_OF_NODE", "n3_OF_NODE"]]),
        checking: [.TypeOK], deadlock: nil)

    package static let twoNodes = Run.run("TwoNodes",
        configuration: .init(nodes: ["n1_OF_NODE", "n2_OF_NODE"], root: "n1_OF_NODE",
                             maxCardinality: 2, edges: [["n1_OF_NODE", "n2_OF_NODE"]]),
        checking: [.TypeOK], deadlock: nil)

    package static let newRoot = Run.run("NewRoot",
        configuration: .init(nodes: ["east", "west"], root: "west", maxCardinality: 2, edges: [["east", "west"]]),
        checking: [.TypeOK], deadlock: nil)

    package static let scenarios = [upstream, twoNodes, newRoot]
}
