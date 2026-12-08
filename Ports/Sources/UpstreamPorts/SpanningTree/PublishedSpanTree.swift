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

    package struct Configuration {
        @TLAName("Nodes") package let nodes: FormalSet<Node>
        @TLAName("Root") package let root: Node
        @TLAName("MaxCardinality") package let maxCardinality: Int
        @TLAName("Edges") package let edges: FormalSet<FormalSet<Node>>
    }

    package struct State {
        @TLAName("mom") package var parent: FormalDictionary<Node, Node>
        @TLAName("dist") package var distanceFromRoot: FormalDictionary<Node, Int>
    }

    package enum Action: String, CaseIterable, Sendable {
        case relax = "Next"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "SpanTree") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers, .finiteSets)
            let nodes = config.nodes
            let root = config.root
            let maxCardinality = config.maxCardinality
            let edges = config.edges
            Assume(nodes.contains(root) && maxCardinality >= nodes.count)
            Assume(edges.allSatisfy { edge in edge.isSubset(of: nodes) && edge.count == 2 })
            let state = State.initially(in: scope,
                parent: .value(FormalDictionary<Node, Node>.mapping(over: nodes) { n in n.expr }),
                distanceFromRoot: .value(FormalDictionary<Node, Int>.mapping(over: nodes) { n in
                If(n == root, then: 0, else: maxCardinality)
            }))

            let relax = Do(Action.relax) {
                With(nodes, nodes) { n, m in
                    Guard(edges.contains(FormalSet<Node>().inserting(n).inserting(m)) && state.distanceFromRoot[m] < 1 + state.distanceFromRoot[n])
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
                    !edges.contains(FormalSet<Node>().inserting(n).inserting(m)) || state.distanceFromRoot[m] == maxCardinality
                }
                let linked = state.distanceFromRoot[n] >= 1 && state.distanceFromRoot[n] < maxCardinality
                    && edges.contains(FormalSet<Node>().inserting(n).inserting(state.parent[n])) && state.distanceFromRoot[n] == state.distanceFromRoot[state.parent[n]] + 1
                return rootIsCorrect || unreachable || linked
            }
            Always("Safety", relax.enabled || postCondition)
            Eventually("Liveness", !relax.enabled)
        }
    }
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

    // Must-fail check for Liveness (<>(~ENABLED Next)), where ENABLED Next is written as relax.enabled.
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
