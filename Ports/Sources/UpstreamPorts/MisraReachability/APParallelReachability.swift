// Workers mark a shared frontier and publish one successor at a time.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/MisraReachability/APParReach.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum APParallelReachabilityModel {
    package struct Configuration {
        @TLAName("Nodes") package let nodes: Set<String>
        @TLAName("Procs") package let workers: Set<String>
        @TLAName("Root") package let root: String
        @TLAName("Succ") @TLADomain(keys: \Configuration.nodes, values: Subsets(of: String.all))
        package let successors: [String: Set<String>]
    }

    package struct State {
        package var marked: Set<String> = []
        @TLAName("vroot") package var frontier: Set<String>
        @TLAName("u") package var current: [String: String]
        @TLAName("toVroot") package var pending: [String: Set<String>]
    }

    package enum Action: Hashable, Sendable {
        @TLAName("a") case claimFrontierNode(process: String)
        @TLAName("b") case markOrRemoveNode(process: String)
        @TLAName("c") case publishNextSuccessor(process: String)
        @TLAName("Terminating") case terminated
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "APParReach") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers, .finiteSets)
            let nodes = config.nodes
            let workers = config.workers
            let root = config.root
            Assume(nodes.contains(root) && !workers.isEmpty)
            Assume(nodes.allSatisfy { node in config.successors[node].isSubset(of: nodes) })
            let state = State.initially(in: scope,
                frontier: .value(Set<String>().inserting(root)),
                current: .value(Dictionary<String, String>.mapping(over: workers) { _ in root }),
                pending: .value(Dictionary<String, Set<String>>.mapping(over: workers) { _ in Set<String>() }))
            Algorithm("ParallelReachability") {
                Each(workers, fairness: .weak) { worker in
                    Do(Action.Label.claimFrontierNode) {
                        If(state.frontier.isEmpty) { Stop() } else: {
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
                            state.pending[worker].set(config.successors[state.current[worker]])
                            Goto(Action.Label.publishNextSuccessor)
                        }
                    }
                    Do(Action.Label.publishNextSuccessor) {
                        If(state.pending[worker].isEmpty) { Goto(Action.Label.claimFrontierNode) } else: {
                            With(state.pending[worker]) { node in
                                state.frontier.insert(node)
                                state.pending[worker].remove(node)
                            }
                            Goto(Action.Label.publishNextSuccessor)
                        }
                    }
                }
                Invariant("Inv") {
                    state.marked.isSubset(of: nodes) && state.frontier.isSubset(of: nodes)
                    Functions(from: workers, to: nodes).contains(state.current)
                    state.pending.keys == workers && workers.allSatisfy { w in state.pending[w].isSubset(of: nodes) }
                    workers.allSatisfy { w in
                        (w.isAt(anyOf: Action.Label.claimFrontierNode, .markOrRemoveNode, .publishNextSuccessor) || Finished(w))
                            && (!(w.isAt(anyOf: Action.Label.claimFrontierNode, .markOrRemoveNode) || Finished(w)) || state.pending[w].isEmpty)
                            && (!w.isAt(anyOf: Action.Label.markOrRemoveNode) || state.frontier.union(state.marked).contains(state.current[w]))
                    }
                }
            }
        }
    }
}

package enum APParallelReachabilityChecks {
    package typealias Run = APParallelReachabilityModel.Machine.ValidationScenario

    private static func check(_ name: String, _ configuration: APParallelReachabilityModel.Configuration) -> Run {
        .run(name, configuration: configuration, checking: [.Inv], behavior: .initialAndNext)
    }

    package static var scenarios: [Run] {
        get throws {
            let nodes: Set<String> = ["n1_OF_NODE", "n2_OF_NODE", "n3_OF_NODE"]
            let neighbors = Dictionary(uniqueKeysWithValues: nodes.map { ($0, nodes.subtracting([$0])) })
            return try [
                check("APParReach", .init(nodes: nodes, workers: ["p1_OF_PROC", "p2_OF_PROC"], root: "n1_OF_NODE", successors: neighbors)),
                check("DirectedPath", .init(nodes: ["start", "end"], workers: ["worker"], root: "start",
                                            successors: ["start": ["end"], "end": []]))
            ]
        }
    }
}
