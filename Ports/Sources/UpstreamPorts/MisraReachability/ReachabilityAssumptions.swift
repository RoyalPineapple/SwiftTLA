// Four identities about reachability, checked over all graphs or over five sampled graphs.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/MisraReachability/MCReachabilityTest.tla
import SwiftTLA
import SwiftTLAMacros

@TLAName("MCReachabilityTest") @TLAModel
package struct ReachabilityAssumptions {
    package enum Node: CaseIterable {
        case n1, n2, n3, n4
    }

    @TLAName("Nodes") package let nodes: Set<Node>
    @TLAName("RandomSuccCount") package let samples: Int

    /// The nodes at the end of a path of at most `nodes.count` nodes that starts in `starts`.
    static func reachableFrom(_ starts: Set<Node>, _ graph: [Node: Set<Node>], _ nodes: Set<Node>) -> Set<Node> {
        closure(nodes.filter { node in starts.contains(node) }, graph, nodes, nodes.count)
    }

    /// Adds the successors of `reached`, `remaining` times. A node that is reachable at all is reachable in fewer
    /// than `nodes.count` steps.
    static func closure(_ reached: Set<Node>, _ graph: [Node: Set<Node>], _ nodes: Set<Node>, _ remaining: Int) -> Set<Node> {
        remaining == 0 ? reached : closure(nodes.filter { next in
            reached.contains(next) || reached.contains { from in graph[from]!.contains(next) }
        }, graph, nodes, remaining - 1)
    }

    static func checkGraph(_ graph: [Node: Set<Node>], _ nodes: Set<Node>) -> Bool {
        let subsets = Set.all(subsetsOf: nodes)
        return subsets.allSatisfy { s in
            let reachable = reachableFrom(s, graph, nodes)
            return s.isSubset(of: reachable)
                && subsets.allSatisfy { t in
                    !s.allSatisfy { n in graph[n]!.isSubset(of: s.union(t)) }
                        || s.union(reachableFrom(t, graph, nodes)) == reachableFrom(s.union(t), graph, nodes)
                }
                && s.allSatisfy { n in
                    reachable.contains(n) && reachable == reachableFrom(s.union(graph[n]!), graph, nodes)
                }
        } && reachableFrom(Set<Node>(), graph, nodes).isEmpty
    }

    static func sampleGraph(_ nodes: Set<Node>, _ subsets: Set<Set<Node>>) -> [Node: Set<Node>] {
        Dictionary(uniqueKeysWithValues: nodes.map { node in (node, randomElement(from: subsets)) })
    }

    @Assumption var reachabilityIdentities: Bool {
        let subsets = Set.all(subsetsOf: nodes)
        return samples == 0
            ? Dictionary.all(from: nodes, to: subsets).allSatisfy { graph in Self.checkGraph(graph, nodes) }
            : Set((1...samples).map { _ in Self.sampleGraph(nodes, subsets) }).allSatisfy { graph in
                Self.checkGraph(graph, nodes)
            }
    }
}

package enum ReachabilityAssumptionsChecks {
    package typealias Run = ReachabilityAssumptions.ValidationScenario

    package static let allGraphs = Run(name: "AllGraphs", configuration: .init(nodes: [.n1, .n2, .n3], samples: 0))
    package static let twoNodes = Run(name: "TwoNodes", configuration: .init(nodes: [.n2, .n4], samples: 0))
    package static let randomGraphs = Run(name: "RandomGraphs", configuration: .init(nodes: [.n1, .n2, .n3, .n4], samples: 5))
}
