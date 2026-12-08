// Four identities about reachability, checked over all graphs or over five sampled graphs.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/MisraReachability/MCReachabilityTest.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum ReachabilityAssumptions {
    package enum Node: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case n1, n2, n3, n4
        package static var defaultValue: Self { .n1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package struct Configuration {
        @TLAName("Nodes") package let nodes: FormalSet<Node>
        @TLAName("RandomSuccCount") package let samples: Int
    }

    package static var spec: TLASpec {
        #spec(configuration: Configuration.self, named: "MCReachabilityTest") { config in
            Extends(.tlc)
            let nodes = config.nodes
            let subsets = Subsets(of: nodes)
            let allGraphs = Functions(from: nodes, to: subsets)
            FormalDefinition("FollowsEdges", taking: [Node].self, Dictionary<Node, FormalSet<Node>>.self) { path, graph -> Expr<Bool> in
                IntRange(1, through: path.count - 1).allSatisfy { i in
                    graph[path[i]].contains(path[i + 1])
                }
            }
            let paths = Sequences(of: nodes, lengths: IntRange(1, through: nodes.count))
            FormalDefinition("ReachableFrom", taking: FormalSet<Node>.self, Dictionary<Node, FormalSet<Node>>.self) { starts, graph -> Expr<FormalSet<Node>> in
                nodes.filter { end in
                    paths.contains { path in
                        starts.contains(path[1]) && path[path.count] == end
                            && FormalCall(as: Bool.self, "FollowsEdges", path, graph)
                    }
                }
            }

            FormalDefinition("CheckGraph", taking: Dictionary<Node, FormalSet<Node>>.self) { graph -> Expr<Bool> in
                subsets.allSatisfy { s in
                    let reachable = FormalCall(as: FormalSet<Node>.self, "ReachableFrom", s, graph)
                    return s.isSubset(of: reachable)
                        && subsets.allSatisfy { t in
                            !s.allSatisfy { n in graph[n].isSubset(of: s.union(t)) }
                                || s.union(FormalCall(as: FormalSet<Node>.self, "ReachableFrom", t, graph))
                                    == FormalCall(as: FormalSet<Node>.self, "ReachableFrom", s.union(t), graph)
                        }
                        && s.allSatisfy { n in reachable.contains(n) && reachable == FormalCall(as: FormalSet<Node>.self, "ReachableFrom", s.union(graph[n]), graph) }
                } && FormalCall(as: FormalSet<Node>.self, "ReachableFrom", FormalSet<Node>(), graph).isEmpty
            }
            let sampledGraphs = IntRange(1, through: config.samples).mapping { _ in
                Dictionary<Node, FormalSet<Node>>.mapping(over: nodes) { _ in RandomElement(from: subsets) }
            }
            Assume(If(config.samples == 0, then: allGraphs.allSatisfy { graph in
                FormalCall(as: Bool.self, "CheckGraph", graph)
            }, else: sampledGraphs.allSatisfy { graph in
                FormalCall(as: Bool.self, "CheckGraph", graph)
            }))
        }
    }
}

package enum ReachabilityAssumptionsChecks {
    package typealias Run = ReachabilityAssumptions.ValidationScenario

    package static let allGraphs = Run(name: "AllGraphs", configuration: .init(nodes: [.n1, .n2, .n3], samples: 0))
    package static let twoNodes = Run(name: "TwoNodes", configuration: .init(nodes: [.n2, .n4], samples: 0))
    package static let randomGraphs = Run(name: "RandomGraphs", configuration: .init(nodes: [.n1, .n2, .n3, .n4], samples: 5))
}
