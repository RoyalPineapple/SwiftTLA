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
    static func ReachableFrom(_ starts: Set<Node>, _ graph: [Node: Set<Node>], _ nodes: Set<Node>) -> Set<Node> {
        Closure(nodes.filter { node in starts.contains(node) }, graph, nodes, nodes.count)
    }

    /// Adds the successors of `reached`, `remaining` times. A node that is reachable at all is reachable in fewer
    /// than `nodes.count` steps.
    static func Closure(_ reached: Set<Node>, _ graph: [Node: Set<Node>], _ nodes: Set<Node>, _ remaining: Int) -> Set<Node> {
        remaining == 0 ? reached : Closure(nodes.filter { next in
            reached.contains(next) || reached.contains { from in graph[from]!.contains(next) }
        }, graph, nodes, remaining - 1)
    }

    static func CheckGraph(_ graph: [Node: Set<Node>], _ nodes: Set<Node>) -> Bool {
        let subsets = Set.all(subsetsOf: nodes)
        return subsets.allSatisfy { s in
            let reachable = ReachableFrom(s, graph, nodes)
            return s.isSubset(of: reachable)
                && subsets.allSatisfy { t in
                    !s.allSatisfy { n in graph[n]!.isSubset(of: s.union(t)) }
                        || s.union(ReachableFrom(t, graph, nodes)) == ReachableFrom(s.union(t), graph, nodes)
                }
                && s.allSatisfy { n in
                    reachable.contains(n) && reachable == ReachableFrom(s.union(graph[n]!), graph, nodes)
                }
        } && ReachableFrom(Set<Node>(), graph, nodes).isEmpty
    }

    static func SampleGraph(_ nodes: Set<Node>, _ subsets: Set<Set<Node>>) -> [Node: Set<Node>] {
        Dictionary(uniqueKeysWithValues: nodes.map { node in (node, randomElement(from: subsets)) })
    }

    @Assumption var reachabilityIdentities: Bool {
        let subsets = Set.all(subsetsOf: nodes)
        return samples == 0
            ? Dictionary.all(from: nodes, to: subsets).allSatisfy { graph in Self.CheckGraph(graph, nodes) }
            : Set((1...samples).map { _ in Self.SampleGraph(nodes, subsets) }).allSatisfy { graph in
                Self.CheckGraph(graph, nodes)
            }
    }
}

package enum ReachabilityAssumptionsChecks {
    package typealias Run = ReachabilityAssumptions.ValidationScenario

    package static let allGraphs = Run(name: "AllGraphs", configuration: .init(nodes: [.n1, .n2, .n3], samples: 0))
    package static let twoNodes = Run(name: "TwoNodes", configuration: .init(nodes: [.n2, .n4], samples: 0))
    package static let randomGraphs = Run(name: "RandomGraphs", configuration: .init(nodes: [.n1, .n2, .n3, .n4], samples: 5))
}
