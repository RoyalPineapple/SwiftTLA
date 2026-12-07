// Nodes update their parent and distance toward a root in the Apalache version of the spanning-
// tree exercise.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/SpanningTree/APSpanTree.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum APSpanTreeModel {
    package struct Configuration {
        @TLAName("Nodes") package let nodes: Set<FormalString>
        @TLAName("Root") package let root: FormalString
        @TLAName("MaxCardinality") package let maxCardinality: Int
        @TLAName("Edges") package let edges: Set<Set<FormalString>>
    }

    package struct State {
        @TLAName("mom") package var parent: Dictionary<FormalString, FormalString>
        @TLAName("dist") package var distanceFromRoot: Dictionary<FormalString, Int>
    }

    package enum Action: String, CaseIterable, Sendable {
        case relax = "Next"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "APSpanTree") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers, .finiteSets)
            let nodes = config.nodes
            Assume(nodes.contains(config.root) && config.maxCardinality >= nodes.count)
            Assume(config.edges.allSatisfy { edge in edge.isSubset(of: nodes) && edge.count == 2 })
            let state = State.initially(in: scope,
                parent: .value(Dictionary<FormalString, FormalString>.mapping(over: nodes) { n in n.expr }),
                distanceFromRoot: .value(Dictionary<FormalString, Int>.mapping(over: nodes) { n in
                    If(n == config.root, then: 0, else: config.maxCardinality)
                }))

            Do(Action.relax) {
                With(nodes, nodes) { n, m in
                    Guard(config.edges.contains(Set<FormalString>().inserting(n).inserting(m)) && state.distanceFromRoot[m] < 1 + state.distanceFromRoot[n])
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
        }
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
