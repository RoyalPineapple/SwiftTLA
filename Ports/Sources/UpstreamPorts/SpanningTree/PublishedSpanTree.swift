// Nodes relax distances and choose a parent along a path toward the root.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/SpanningTree/SpanTree.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum PublishedSpanTreeModel {
    package enum Node: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case n1, n2, n3, n4, n5
        package static var defaultValue: Self { .n1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package struct State {
        @TLAName("mom") package var parent: FormalDictionary<Node, Node>
        @TLAName("dist") package var distanceFromRoot: FormalDictionary<Node, Int>
    }

    package enum Action: String, CaseIterable, Sendable {
        case relax = "Next"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "SpanTree") { (scope: SpecificationScope) in
            Extends(.integers, .finiteSets)
            let nodes = scope.parameter(tlaName: "Nodes", as: Set<Node>.self, in: Subsets(of: Node.all.assuming(Set<Node>.self)))
            let root = scope.parameter(tlaName: "Root", as: Node.self, in: nodes)
            let maxCardinality = scope.parameter(tlaName: "MaxCardinality", as: Int.self, in: Int.all)
            Assume(nodes.contains(root) && maxCardinality >= 0 && maxCardinality >= nodes.count)
            let possibleEdges = Subsets(of: nodes).filter { edge in edge.count == 2 }
            let edges = scope.parameter(tlaName: "Edges", as: Set<Set<Node>>.self, in: Subsets(of: possibleEdges.assuming(Set<Set<Node>>.self)))
            Assume(edges.allSatisfy { edge in edge.isSubset(of: nodes) && edge.count == 2 })
            let state = State.initially(in: scope,
                parent: .value(FormalDictionary<Node, Node>.mapping(over: nodes) { n in n.expr }),
                distanceFromRoot: .value(FormalDictionary<Node, Int>.mapping(over: nodes) { n in
                If(n == root, then: 0, else: maxCardinality)
            }))

            let relax = Do(Action.relax) {
                With(nodes, nodes) { n, m in
                    Guard(edges.contains(Set<Node>().inserting(n).inserting(m)) && state.distanceFromRoot[m] < 1 + state.distanceFromRoot[n])
                    With(IntRange(state.distanceFromRoot[m] + 1, through: state.distanceFromRoot[n] - 1)) { distance in
                        state.distanceFromRoot[n].set(distance)
                        state.parent[n].set(m)
                    }
                }
            }
            WeakFairnessNext()
            Invariant("TypeOK") {
                Functions(from: nodes, to: nodes).contains(state.parent)
                state.distanceFromRoot.keys == nodes && nodes.allSatisfy { n in state.distanceFromRoot[n] >= 0 }
            }

            let postCondition = nodes.allSatisfy { n in
                let rootIsCorrect = n == root && state.distanceFromRoot[n] == 0 && state.parent[n] == n
                let unreachable = state.distanceFromRoot[n] == maxCardinality && state.parent[n] == n && nodes.allSatisfy { m in
                    !edges.contains(Set<Node>().inserting(n).inserting(m)) || state.distanceFromRoot[m] == maxCardinality
                }
                let linked = state.distanceFromRoot[n] >= 1 && state.distanceFromRoot[n] < maxCardinality
                    && edges.contains(Set<Node>().inserting(n).inserting(state.parent[n])) && state.distanceFromRoot[n] == state.distanceFromRoot[state.parent[n]] + 1
                return rootIsCorrect || unreachable || linked
            }
            Always("Safety", relax.enabled || postCondition)
            Eventually("Liveness", !relax.enabled)
        }
    }
}

package enum PublishedSpanTreeChecks {
    package typealias Run = PublishedSpanTreeModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                     configuration: .init(nodes: [.n1, .n2, .n3, .n4, .n5], root: .n1, maxCardinality: 6, edges: [[.n1, .n2], [.n1, .n3], [.n2, .n3], [.n2, .n4], [.n3, .n4], [.n3, .n5], [.n4, .n5]]),
                     checking: [.TypeOK, .Safety, .Liveness],
                     deadlock: nil)
        }
    }

    package static var threeNodes: Run {
        get throws {
            try .run("ThreeNodes",
                     configuration: .init(nodes: [.n1, .n2, .n3], root: .n1, maxCardinality: 3, edges: [[.n1, .n2], [.n2, .n3]]),
                     checking: [.TypeOK, .Safety, .Liveness],
                     deadlock: nil)
        }
    }

    package static var scenarios: [Run] { get throws { try [upstream, threeNodes] } }
}
