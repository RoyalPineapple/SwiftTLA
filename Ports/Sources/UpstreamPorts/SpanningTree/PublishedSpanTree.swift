// Nodes relax distances and choose a parent along a path toward the root.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SpanningTree/SpanTree.tla

import SwiftTLA
import SwiftTLAMacros

@Fair
@TLAModel
package struct PublishedSpanTreeModel {
    package enum Node: CaseIterable {
        case n1, n2, n3, n4, n5
    }

    @TLAName("Nodes") package let nodes: Set<Node>
    @TLAName("Root") package let root: Node
    @TLAName("MaxCardinality") package let maxCardinality: Int
    @TLAName("Edges") package let edges: Set<Set<Node>>

    @TLAName("mom") private(set) package var parent: [Node: Node]
    @TLAName("dist") private(set) package var distanceFromRoot: [Node: Int]

    init(nodes: Set<Node>, root: Node, maxCardinality: Int, edges: Set<Set<Node>>) {
        self.nodes = nodes
        self.root = root
        self.maxCardinality = maxCardinality
        self.edges = edges
        parent = Dictionary(uniqueKeysWithValues: nodes.map { n in (n, n) })
        distanceFromRoot = Dictionary(uniqueKeysWithValues: nodes.map { n in (n, n == root ? 0 : maxCardinality) })
    }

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

    var postCondition: Bool {
        nodes.allSatisfy { n in
            (n == root && distanceFromRoot[n]! == 0 && parent[n]! == n)
                || (distanceFromRoot[n]! == maxCardinality && parent[n]! == n && nodes.allSatisfy { m in
                    !edges.contains(Set([n, m])) || distanceFromRoot[m]! == maxCardinality
                })
                || (distanceFromRoot[n]! >= 1 && distanceFromRoot[n]! < maxCardinality
                    && edges.contains(Set([n, parent[n]!]))
                    && distanceFromRoot[n]! == distanceFromRoot[parent[n]!]! + 1)
        }
    }

    @TLAName("Safety") @Temporal var safety: TemporalProperty { .always(isEnabled(.action(.relax)) || postCondition) }
    @TLAName("Liveness") @Temporal var liveness: TemporalProperty { .eventually(!isEnabled(.action(.relax))) }
}

package enum PublishedSpanTreeChecks {
    package typealias Run = PublishedSpanTreeModel.Machine.ValidationScenario

    package static let upstream = Run.run("Upstream",
        configuration: .init(nodes: [.n1, .n2, .n3, .n4, .n5], root: .n1, maxCardinality: 6, edges: [[.n1, .n2], [.n1, .n3], [.n2, .n3], [.n2, .n4], [.n3, .n4], [.n3, .n5], [.n4, .n5]]),
        checking: [.TypeOK, .Safety, .Liveness],
        deadlock: nil)

    package static let threeNodes = Run.run("ThreeNodes",
        configuration: .init(nodes: [.n1, .n2, .n3], root: .n1, maxCardinality: 3, edges: [[.n1, .n2], [.n2, .n3]]),
        checking: [.TypeOK, .Safety, .Liveness],
        deadlock: nil)

    // Must-fail check for Liveness (<>(~ENABLED Next)).
    // INIT/NEXT drops WF_vars(Next), so a behavior may stutter at Init. There Next is enabled:
    // for n = n2 and m = n1, dist[n1] = 0 < 1 + dist[n2] = 4, and (0 + 1)..(3 - 1) is not empty.
    package static let unfairThreeNodes = Run.run("UnfairThreeNodes",
        configuration: .init(nodes: [.n1, .n2, .n3], root: .n1, maxCardinality: 3, edges: [[.n1, .n2], [.n2, .n3]]),
        checking: [.TypeOK, .Safety],
        expectingViolations: [.Liveness],
        deadlock: nil,
        behavior: .initialAndNext)

    package static let scenarios = [upstream, threeNodes, unfairThreeNodes]
}
