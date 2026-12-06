// Choose any undirected graph on the configured nodes, then update parent pointers and distances toward the root.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/SpanningTree/SpanTreeTest.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum AllGraphSpanTreesModel {
    package enum Node: String, CaseIterable, FiniteTLAValueDomain {
        case n1, n2, n3, n4, n5
        package static var defaultValue: Self { .n1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    private enum Step: String, CaseIterable { case relax = "Next" }

    package static var spec: TLASpec {
        #spec("SpanTreeTest") { scope in
            Extends(.integers, .finiteSets)
            let nodes = scope.parameter(tlaName: "Nodes", as: Set<Node>.self, in: Subsets(of: Node.all.assuming(Set<Node>.self)))
            let root = scope.parameter(tlaName: "Root", as: Node.self, in: nodes)
            let maxCardinality = scope.parameter(tlaName: "MaxCardinality", as: Int.self, in: Int.all)
            Assume(nodes.contains(root) && maxCardinality >= 0 && maxCardinality >= nodes.count)
            let possibleEdges = Where(Subsets(of: nodes)) { edge in edge.count == 2 }
            let edges = scope.sharedVar(tlaName: "Edges", initiallyIn: Subsets(of: possibleEdges))
            let parent = scope.sharedVar(tlaName: "mom", initial: Dictionary<Node, Node>.mapping(over: nodes) { n in n.expr })
            let distanceFromRoot = scope.sharedVar(tlaName: "dist", initial: Dictionary<Node, Int>.mapping(over: nodes) { n in
                If(n == root, then: 0, else: maxCardinality)
            })

            let relax = Do(Step.relax) {
                With(nodes, nodes) { n, m in
                    Guard(edges.contains(Set<Node>().inserting(n).inserting(m)) && distanceFromRoot[m] < 1 + distanceFromRoot[n])
                    With(IntRange(distanceFromRoot[m] + 1, through: distanceFromRoot[n] - 1)) { distance in
                        distanceFromRoot[n].set(distance)
                        parent[n].set(m)
                    }
                }
            }
            WeakFairnessNext()
            Invariant("TypeOK") {
                Functions(from: nodes, to: nodes).contains(parent)
                distanceFromRoot.keys == nodes && nodes.allSatisfy { n in distanceFromRoot[n] >= 0 }
                edges.allSatisfy { edge in edge.isSubset(of: nodes) && edge.count == 2 }
            }

            let postCondition = nodes.allSatisfy { n in
                let rootIsCorrect = n == root && distanceFromRoot[n] == 0 && parent[n] == n
                let unreachable = distanceFromRoot[n] == maxCardinality && parent[n] == n && nodes.allSatisfy { m in
                    !edges.contains(Set<Node>().inserting(n).inserting(m)) || distanceFromRoot[m] == maxCardinality
                }
                let linked = distanceFromRoot[n] >= 1 && distanceFromRoot[n] < maxCardinality
                    && edges.contains(Set<Node>().inserting(n).inserting(parent[n])) && distanceFromRoot[n] == distanceFromRoot[parent[n]] + 1
                return rootIsCorrect || unreachable || linked
            }
            Always("Safety", relax.enabled || postCondition)
            Eventually("Liveness", postCondition)
        }
    }
}

package enum AllGraphSpanTreesChecks {
    package typealias Run = AllGraphSpanTreesModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                     configuration: .init(nodes: [.n1, .n2, .n3, .n4], root: .n1, maxCardinality: 5),
                     checking: [.TypeOK, .Safety, .Liveness],
                     deadlock: nil)
        }
    }

    package static var threeNodes: Run {
        get throws {
            try .run("ThreeNodes",
                     configuration: .init(nodes: [.n1, .n2, .n3], root: .n1, maxCardinality: 3),
                     checking: [.TypeOK, .Safety, .Liveness],
                     deadlock: nil)
        }
    }

    package static var fiveNodes: Run {
        get throws {
            try .run("FiveNodes",
                     configuration: .init(nodes: [.n1, .n2, .n3, .n4, .n5], root: .n1, maxCardinality: 5),
                     checking: [.TypeOK, .Safety, .Liveness],
                     deadlock: nil)
        }
    }

    package static var scenarios: [Run] { get throws { try [upstream, threeNodes, fiveNodes] } }
}
