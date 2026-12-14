// Processes broadcast messages along graph edges to build a spanning tree in the Apalache
// variant.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/spanning/APspanning.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum APSpanningModel {
    package struct Configuration {
        @TLAName("Proc") package let processes: Set<String>
        @TLAName("NoPrnt") package let noParent: String
        package let root: String
        @TLADomain(keys: \Configuration.processes, values: Subsets(of: String.all))
        package let neighbors: [String: Set<String>]
    }

    package struct State {
        @TLAName("prnt") package var parent: [String: String]
        @TLAName("rpt") package var reported: [String: Bool]
        @TLAName("msg") package var messages: Set<Pair<String, String>> = []
    }

    package enum Action: String, CaseIterable, Sendable {
        case takeSpanningTreeStep = "Next"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "APspanning") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers)
            let processes = config.processes
            let root = config.root
            let pairs = processes.flatMapping { (source: WithValue<String>) in
                processes.mapping { (destination: WithValue<String>) in Pair<String, String>.literal(source, destination) }
            }
            Assume(!processes.contains(config.noParent))
            Assume(processes.allSatisfy { node in config.neighbors[node].isSubset(of: processes) })
            let missing = config.noParent
            let state = State.initially(in: scope,
                parent: .value(Dictionary<String, String>.mapping(over: processes) { _ in missing }),
                reported: .value(Dictionary<String, Bool>.mapping(over: processes) { _ in false }))

            Do(Action.takeSpanningTreeStep) {
                With(processes, processes) { (node: WithValue<String>, candidateParent: WithValue<String>) in
                    let incomingMessage = Pair<String, String>.literal(candidateParent, node)
                    If(node != root && state.parent[node] == missing && state.messages.contains(incomingMessage)) {
                        state.parent[node].set(candidateParent.expr)
                    } else: {
                        Either {
                            When(node == root || state.parent[node] != missing) {
                                With(processes) { destination in
                                    let link = Pair<String, String>.literal(node, destination)
                                    Guard(config.neighbors[node].contains(destination) && !state.messages.contains(link))
                                    state.messages.insert(link)
                                }
                            }
                            When(state.parent[node] != missing && !state.reported[node]) { state.reported[node].set(true) }
                            When(true) { Skip() }
                        }
                    }
                }
            }
            Invariant("TypeOK") {
                processes.allSatisfy { node in
                    state.parent[node] == missing || config.neighbors[node].contains(state.parent[node])
                }
                Functions(from: processes, to: Bool.all).contains(state.reported)
                state.messages.isSubset(of: pairs)
            }
        }
    }
}

package enum APSpanningChecks {
    package typealias Run = APSpanningModel.Machine.ValidationScenario

    package static var scenarios: [Run] {
        get throws {
            try [
                .run("APspanning", configuration: .init(
                    processes: ["p1_OF_PROC", "p2_OF_PROC", "p3_OF_PROC"], noParent: "noprnt_OF_PROC", root: "p1_OF_PROC",
                    neighbors: ["p1_OF_PROC": ["p2_OF_PROC"], "p2_OF_PROC": ["p1_OF_PROC", "p3_OF_PROC"], "p3_OF_PROC": ["p2_OF_PROC"]]),
                    checking: [.TypeOK], behavior: .initialAndNext),
                .run("TwoPeers", configuration: .init(processes: ["east", "west"], noParent: "unset", root: "west",
                    neighbors: ["east": ["west"], "west": ["east"]]), checking: [.TypeOK], behavior: .initialAndNext),
                // Must-fail check for the rewritten TypeOK: upstream requires <<i, prnt[i]>> \in nbrs.
                // NoPrntFact does not require nbrs to be symmetric. Here hub sends to left, left adopts
                // prnt = hub, and <<left, hub>> is not in nbrs, so upstream TypeOK is false.
                .run("OneWayLinks", configuration: .init(processes: ["hub", "left", "right"], noParent: "unset", root: "hub",
                    neighbors: ["hub": ["left", "right"], "left": [], "right": []]),
                    checking: [], expectingViolations: [.TypeOK], behavior: .initialAndNext)
            ]
        }
    }
}
