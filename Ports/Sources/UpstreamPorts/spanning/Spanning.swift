// Messages spread from a root through a network to build a spanning tree.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/spanning/spanning.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum SpanningModel {
    package enum MissingParent: String, CaseIterable, FiniteTLAValueDomain {
        case none = "NoPrnt"
        package static var defaultValue: Self { .none }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package struct Configuration {
        @TLAName("Proc") package let processes: Set<Int>
        @TLAName("NoPrnt") package let noParent: MissingParent
        package let root: Int
        @TLADomain(keys: \Configuration.processes, values: Subsets(of: Int.all))
        package let neighbors: [Int: Set<Int>]
    }

    package typealias Parent = OneOf<Int, MissingParent>
    package struct State {
        @TLAName("prnt") package var parent: [Int: Parent]
        @TLAName("rpt") package var reported: [Int: Bool]
        @TLAName("msg") package var messages: Set<Pair<Int, Int>> = Set<Pair<Int, Int>>()
    }

    package enum Action: String, CaseIterable, Sendable {
        case takeSpanningTreeStep = "Next"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "Spanning") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers)
            let processes = config.processes
            let root = config.root
            let pairs = processes.flatMapping { (source: WithValue<Int>) in
                processes.mapping { (destination: WithValue<Int>) in Pair<Int, Int>.literal(source, destination) }
            }
            Assume(processes.allSatisfy { node in config.neighbors[node].isSubset(of: processes) })
            let missing = Parent.second(config.noParent)
            let state = State.initially(in: scope,
                parent: .value(Dictionary<Int, Parent>.mapping(over: processes) { _ in missing }),
                reported: .value(Dictionary<Int, Bool>.mapping(over: processes) { _ in false }))

            Do(Action.takeSpanningTreeStep) {
                With(processes, processes) { node, candidateParent in
                    let incomingMessage = Pair<Int, Int>.literal(candidateParent, node)
                    If(node != root && state.parent[node] == missing && state.messages.contains(incomingMessage)) {
                        state.parent[node].set(Parent.first(candidateParent))
                    } else: {
                        Either {
                            When(node == root || state.parent[node] != missing) {
                                With(processes) { destination in
                                    let link = Pair<Int, Int>.literal(node, destination)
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
            WeakFairnessNext()

            Invariant("TypeOK") {
                processes.allSatisfy { node in
                    state.parent[node] == missing || processes.contains { parent in
                        state.parent[node] == Parent.first(parent) && config.neighbors[node].contains(parent)
                    }
                }
                Functions(from: processes, to: Bool.all).contains(state.reported)
                state.messages.isSubset(of: pairs)
            }
            Invariant("SntMsg") {
                processes.allSatisfy { node in
                    node == root || state.parent[node] != missing
                        || processes.allSatisfy { destination in !state.messages.contains(Pair<Int, Int>.literal(node, destination)) }
                }
            }
        }
    }
}

package enum SpanningChecks {
    package typealias Run = SpanningModel.Machine.ValidationScenario

    package static var scenarios: [Run] {
        get throws {
            try [
                .run("broadcast", configuration: .init(processes: [1, 2, 3], noParent: .none, root: 1,
                    neighbors: [1: [2, 3], 2: [], 3: []]), checking: [.SntMsg], expectingViolations: [.TypeOK]),
                .run("TwoPeers", configuration: .init(processes: [7, 9], noParent: .none, root: 9,
                    neighbors: [7: [9], 9: [7]]), checking: [.SntMsg, .TypeOK])
            ]
        }
    }
}
