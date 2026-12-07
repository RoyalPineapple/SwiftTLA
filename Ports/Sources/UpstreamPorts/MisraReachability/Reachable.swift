// A work list discovers all nodes reachable from the starting node.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/MisraReachability/Reachable.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum ReachableModel {
    package enum Node: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case n1, n2, n3, n4
        package static var defaultValue: Self { .n1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package struct Configuration {
        @TLAName("Nodes") package let nodes: FormalSet<Node>
        @TLAName("Root") package let start: Node
    }

    package struct State {
        package var marked: FormalSet<Node>
        @TLAName("vroot") package var frontier: FormalSet<Node>
        @TLAName("pc") package var location: String = "a"
    }

    package enum Action: String, CaseIterable, Sendable {
        case processFrontierOrFinish = "a"
        case terminating = "Terminating"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "MCReachable") { (scope: SpecificationScope, config: Configuration.Fields) in
            let nodes = config.nodes
            let start = config.start
            let root = FormalSet<Node>().inserting(start)
            let pairs = Subsets(of: nodes).filter { neighbors in neighbors.count == 2 }
            let successors = Select(from: Functions(from: nodes, to: pairs)) { _ in true }

            FormalDefinition("FollowsEdges", taking: [Node].self, FormalDictionary<Node, FormalSet<Node>>.self) { path, graph -> Expr<Bool> in
                IntRange(1, through: path.count - 1).allSatisfy { i in
                    graph[path[i]].contains(path[i + 1])
                }
            }
            let paths = Sequences(of: nodes, lengths: IntRange(1, through: nodes.count))
            FormalDefinition("ReachableFrom", taking: FormalSet<Node>.self, FormalDictionary<Node, FormalSet<Node>>.self) { starts, graph -> Expr<FormalSet<Node>> in
                nodes.filter { end in
                    paths.contains { path in
                        starts.contains(path[1]) && path[path.count] == end
                            && FormalCall(as: Bool.self, "FollowsEdges", path, graph)
                    }
                }
            }

            let state = State.initially(in: scope,
                marked: .value(FormalSet<Node>()), frontier: .value(root))

            let processFrontierOrFinish = Do(Action.processFrontierOrFinish) {
                Guard(state.location == "a")
                If(state.frontier.isEmpty) {
                    state.location.set("Done")
                } else: {
                    With(state.frontier) { node in
                        If(state.marked.contains(node)) {
                            state.frontier.remove(node)
                        } else: {
                            state.marked.insert(node)
                            state.frontier.formUnion(successors[node])
                        }
                    }
                }
            }
            let terminating = Do(Action.terminating) {
                Guard(state.location == "Done")
                Skip()
            }
            WeakFairness(anyOf: [processFrontierOrFinish, terminating])

            let wellTyped = state.marked.isSubset(of: nodes) && state.frontier.isSubset(of: nodes)
                && Set<String>(["a", "Done"]).contains(state.location) && (state.location != "Done" || state.frontier.isEmpty)
            let discovered = state.marked.union(state.frontier)
            let reachable = FormalCall(as: FormalSet<Node>.self, "ReachableFrom", root, successors)
            let remaining = FormalCall(as: FormalSet<Node>.self, "ReachableFrom", state.frontier, successors)
            Invariant("TypeOK") { wellTyped }
            Invariant("Inv1") { wellTyped && state.marked.allSatisfy { node in successors[node].isSubset(of: discovered) } }
            Invariant("Inv2") { state.marked.union(remaining) == FormalCall(as: FormalSet<Node>.self, "ReachableFrom", discovered, successors) }
            Invariant("Inv3") { reachable == state.marked.union(remaining) }
            Invariant("PartialCorrectness") { state.location != "Done" || state.marked == reachable }
            Eventually("Termination", state.location == "Done")
        }
    }
}

package enum ReachableChecks {
    package typealias Run = ReachableModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                     configuration: .init(nodes: [.n1, .n2, .n3, .n4], start: .n1),
                     checking: [.TypeOK, .Inv1, .Inv2, .Inv3, .PartialCorrectness, .Termination])
        }
    }

    package static var twoNodes: Run {
        get throws {
            try .run("TwoNodes",
                     configuration: .init(nodes: [.n2, .n3], start: .n2),
                     checking: [.TypeOK, .Inv1, .Inv2, .Inv3, .PartialCorrectness, .Termination])
        }
    }
}
