// Workers share a frontier. Unpublished discoveries belong to the sequential frontier until transferred.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/MisraReachability/ParReach.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum ParallelReachableModel {
    package enum Node: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case n1, n2, n3, n4
        package static var defaultValue: Self { .n1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package enum Worker: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case p1, p2
        package static var defaultValue: Self { .p1 }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package struct Configuration {
        @TLAName("Nodes") package let nodes: FormalSet<Node>
        @TLAName("Root") package let start: Node
        @TLAName("Procs") package let workers: FormalSet<Worker>
    }

    package struct State {
        package var marked: FormalSet<Node>
        @TLAName("vroot") package var frontier: FormalSet<Node>
        @TLAName("u") package var current: FormalDictionary<Worker, Node>
        @TLAName("toVroot") package var pending: FormalDictionary<Worker, FormalSet<Node>>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("a") case claimFrontierNode(process: Worker)
        @TLAName("b") case markOrRemoveNode(process: Worker)
        @TLAName("c") case publishNextSuccessor(process: Worker)
        @TLAName("Terminating") case terminated
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "MCParReach") { (scope: SpecificationScope, config: Configuration.Fields) in
            let nodes = config.nodes
            let start = config.start
            let workers = config.workers
            let pairs = Subsets(of: nodes).filter { neighbors in neighbors.count == 2 }
            let successors = Select(from: Functions(from: nodes, to: pairs)) { _ in true }
            let state = State.initially(in: scope,
                marked: .value(FormalSet<Node>()), frontier: .value(FormalSet<Node>().inserting(start)),
                current: .value(FormalDictionary<Worker, Node>.mapping(over: workers) { _ in start }),
                pending: .value(FormalDictionary<Worker, FormalSet<Node>>.mapping(over: workers) { _ in FormalSet<Node>() }))
            Algorithm("ParReach") {
                Each(workers, fairness: .weak) { worker in
                    // Choosing a node leaves it on the frontier, so two workers can pick the same node before either marks it.
                    Do(Action.Label.claimFrontierNode) {
                        If(state.frontier.isEmpty) {
                            Stop()
                        } else: {
                            With(state.frontier) { node in state.current[worker].set(node) }
                            Goto(Action.Label.markOrRemoveNode)
                        }
                    }
                    Do(Action.Label.markOrRemoveNode) {
                        If(state.marked.contains(state.current[worker])) {
                            state.frontier.remove(state.current[worker])
                            Goto(Action.Label.claimFrontierNode)
                        } else: {
                            state.marked.insert(state.current[worker])
                            state.pending[worker].set(successors[state.current[worker]])
                            Goto(Action.Label.publishNextSuccessor)
                        }
                    }
                    Do(Action.Label.publishNextSuccessor) {
                        If(state.pending[worker].isEmpty) {
                            Goto(Action.Label.claimFrontierNode)
                        } else: {
                            With(state.pending[worker]) { node in
                                state.frontier.insert(node)
                                state.pending[worker].set(state.pending[worker].removing(node))
                            }
                            Goto(Action.Label.publishNextSuccessor)
                        }
                    }
                }
            }
            let done = workers.allSatisfy { q in Finished(q) }
            Invariant("Inv") {
                state.marked.isSubset(of: nodes) && state.frontier.isSubset(of: nodes)
                state.current.keys == workers && state.pending.keys == workers
                workers.allSatisfy { q in
                    nodes.contains(state.current[q]) && state.pending[q].isSubset(of: nodes)
                        && (q.isAt(anyOf: Action.Label.claimFrontierNode, .markOrRemoveNode, .publishNextSuccessor) || Finished(q))
                        && (q.isAt(anyOf: Action.Label.publishNextSuccessor) || state.pending[q].isEmpty)
                        && (!q.isAt(anyOf: Action.Label.markOrRemoveNode) || state.frontier.union(state.marked).contains(state.current[q]))
                }
            }
            let sequential = Instance(of: ReachableModel.Machine.self) {
                Bind(\.nodes, projecting: nodes)
                Bind(\.start, projecting: start)
            }
            // The sequential machine discovers all successors at once. Moving one from a worker to vroot leaves this union unchanged.
            let frontier = state.frontier.union(workers.flatMapping { q in state.pending[q] })
            let control = If(done, then: "Done", else: "a")
            Refinement("Refines", instance: sequential) {
                Map(\.marked, projecting: state.marked)
                Map(\.frontier, projecting: frontier)
                Map(\.location, projecting: control)
            }
        }
    }
}

package enum ParallelReachableChecks {
    package typealias Run = ParallelReachableModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                     configuration: .init(nodes: [.n1, .n2, .n3, .n4], start: .n1, workers: [.p1, .p2]),
                     checking: [.Inv, .Refines])
        }
    }

    package static var twoNodes: Run {
        get throws {
            try .run("TwoNodes",
                     configuration: .init(nodes: [.n2, .n3], start: .n2, workers: [.p2]),
                     checking: [.Inv, .Refines])
        }
    }
}
